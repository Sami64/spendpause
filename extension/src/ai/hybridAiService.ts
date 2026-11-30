import { initializeApp, getApps, type FirebaseApp } from 'firebase/app';
import {
  initializeAppCheck,
  CustomProvider,
  getToken as getAppCheckToken,
  type AppCheck,
} from 'firebase/app-check';
import {
  getAI,
  getGenerativeModel,
  GoogleAIBackend,
  InferenceMode,
  InferenceSource as FirebaseInferenceSource,
  Schema,
  type AI,
} from 'firebase/ai';
import {
  CLOUD_FALLBACK_MODEL,
  FIREBASE_CONFIG,
  SEARCH_GROUNDING_MODEL,
  getAppCheckDebugToken,
} from '../config/firebaseConfig';
import { sanitizeCheckoutPayload } from '../core/sanitizer';
import { formatMinorUnits, normalizeCurrencyCode } from '../core/money';
import { needsSearchProduct } from '../core/priceSearch';
import type {
  InferenceSource,
  OnlineAlternativesResult,
  ParsedPurchaseCheck,
  SanitizedCheckoutPayload,
  SearchCitation,
  SearchSourceLink,
} from '../core/types';

declare global {
  interface GlobalThis {
    FIREBASE_APPCHECK_DEBUG_TOKEN?: boolean | string;
    LanguageModel?: BrowserLanguageModel;
  }
}

const checkoutLanguageOptions = {
  expectedInputs: [{ type: 'text' as const, languages: ['en'] }],
  expectedOutputs: [{ type: 'text' as const, languages: ['en'] }],
};

interface BrowserLanguageModel {
  availability(options?: typeof checkoutLanguageOptions): Promise<string>;
  create(options: typeof checkoutLanguageOptions & {
    monitor: (monitor: EventTarget) => void;
  }): Promise<{ destroy(): void }>;
}

let cachedApp: FirebaseApp | null = null;
let cachedAppCheck: AppCheck | null = null;
let cachedAi: AI | null = null;

export interface DeviceModelReadiness {
  promptApiPresent: boolean;
  availability: string;
  readyForOffline: boolean;
  appCheckInitialized: boolean;
  appCheckMode: 'debug' | 'custom' | 'uninitialized';
}

export function ensureFirebaseRuntime(): {
  app: FirebaseApp;
  appCheck: AppCheck;
  ai: AI;
} {
  if (!cachedApp) {
    const existing = getApps();
    cachedApp = existing.length > 0 ? existing[0] : initializeApp(FIREBASE_CONFIG);
  }

  if (!cachedAppCheck) {
    const debugToken = getAppCheckDebugToken();
    const g = globalThis as unknown as {
      FIREBASE_APPCHECK_DEBUG_TOKEN?: boolean | string;
    };
    if (debugToken !== null) {
      g.FIREBASE_APPCHECK_DEBUG_TOKEN = debugToken;
    }

    // In MV3 extensions, external reCAPTCHA scripts are blocked by extension CSP.
    // In local dev/submission builds, Firebase App Check intercepts via DebugProvider
    // when self.FIREBASE_APPCHECK_DEBUG_TOKEN is set. Production builds swap in a
    // verified CustomProvider token broker.
    cachedAppCheck = initializeAppCheck(cachedApp, {
      provider: new CustomProvider({
        getToken: async () => {
          throw new Error(
            'App Check requires either a registered debug token in development or a configured production token broker.'
          );
        },
      }),
      isTokenAutoRefreshEnabled: true,
    });
  }

  if (!cachedAi) {
    cachedAi = getAI(cachedApp, { backend: new GoogleAIBackend() });
  }

  return { app: cachedApp, appCheck: cachedAppCheck, ai: cachedAi };
}

export async function verifyAppCheckToken(): Promise<{
  ok: boolean;
  expiresAtMs?: number;
  error?: string;
}> {
  try {
    const { appCheck } = ensureFirebaseRuntime();
    const tokenResult = await getAppCheckToken(appCheck, false);
    return {
      ok: Boolean(tokenResult.token && tokenResult.token.length > 20),
      expiresAtMs: Date.now() + 55 * 60 * 1000,
    };
  } catch (err) {
    return {
      ok: false,
      error: err instanceof Error ? err.message : String(err),
    };
  }
}

export async function getDeviceModelReadiness(): Promise<DeviceModelReadiness> {
  const model = (globalThis as { LanguageModel?: BrowserLanguageModel }).LanguageModel;
  const promptApiPresent = typeof model?.availability === 'function' && typeof model.create === 'function';

  let availability = 'unavailable';
  if (promptApiPresent) {
    try {
      availability = await model.availability(checkoutLanguageOptions);
    } catch {
      try {
        availability = await model.availability();
      } catch {
        availability = 'unavailable';
      }
    }
  }

  const debugToken = getAppCheckDebugToken();
  return {
    promptApiPresent,
    availability,
    readyForOffline: availability === 'available' || availability === 'readily',
    appCheckInitialized: cachedAppCheck !== null,
    appCheckMode: debugToken !== null ? 'debug' : 'custom',
  };
}

export async function prepareOnDeviceModel(
  onProgress: (percent: number) => void
): Promise<void> {
  const model = (globalThis as { LanguageModel?: BrowserLanguageModel }).LanguageModel;
  if (!model?.create) throw new Error('On-device AI is unavailable.');

  const session = await model.create({
    ...checkoutLanguageOptions,
    monitor(monitor) {
      monitor.addEventListener('downloadprogress', (event) => {
        const { loaded, total } = event as ProgressEvent;
        if (Number.isFinite(loaded) && loaded >= 0 && Number.isFinite(total) && total > 0) {
          onProgress((loaded / total) * 100);
        }
      });
    },
  });
  session.destroy();
}

function buildCheckoutPrompt(payload: SanitizedCheckoutPayload): string {
  return [
    'Extract structured purchase check fields from ONLY the Visible summary below.',
    'Return ONLY valid JSON with keys: productTitle (string), merchantName (string), amountMinor (integer minor units or null if uncertain/range), currency (3-letter ISO code), suggestedCategory (one of: Groceries, Shopping, Transport, Dining, Bills & Utilities, Health, Entertainment, Other), confidence (number 0..1).',
    'Rules:',
    '- Read the exact Order Total from the Visible summary and convert major units to integer minor units by multiplying by 100 (remove decimal point).',
    '- Use "Shopping" for retail items such as electronics, consoles, earbuds, headphones, clothing, shoes, home goods, and general e-commerce orders.',
    '- Use "Entertainment" only for streaming subscriptions, movies, concerts, or digital-only tickets.',
    '- If the total is a range or says calculated later, set amountMinor to null and confidence <= 0.4.',
    '- NEVER invent, guess, or copy numbers not explicitly written in the Visible summary.',
    '',
    `Merchant: ${payload.merchantName}`,
    `Product: ${payload.productTitle}`,
    `Currency hint: ${payload.currency}`,
    payload.totalMinor !== null
      ? `Detected DOM Order Total (minor units): ${payload.totalMinor}`
      : 'Detected DOM Order Total: unknown',
    `Visible summary:\n${payload.visibleSummaryText}`,
  ].join('\n');
}

const VALID_CATEGORIES = new Set([
  'Groceries',
  'Shopping',
  'Transport',
  'Dining',
  'Bills & Utilities',
  'Health',
  'Entertainment',
  'Other',
]);

function extractJsonObject(rawText: string): Record<string, unknown> | null {
  const trimmed = rawText.trim();
  const fenced = trimmed.match(/```(?:json)?\s*([\s\S]*?)```/i);
  const candidate = fenced ? fenced[1].trim() : trimmed;
  const start = candidate.indexOf('{');
  const end = candidate.lastIndexOf('}');
  if (start === -1 || end === -1 || end <= start) return null;
  try {
    const parsed = JSON.parse(candidate.slice(start, end + 1));
    return parsed && typeof parsed === 'object'
      ? (parsed as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

export async function analyzeCheckoutWithFirebaseAI(params: {
  rawPayload: Record<string, unknown>;
  allowCloudFallback: boolean;
  forceMode?: 'PREFER_ON_DEVICE' | 'ONLY_ON_DEVICE' | 'ONLY_IN_CLOUD';
}): Promise<ParsedPurchaseCheck> {
  const sanitized = sanitizeCheckoutPayload(params.rawPayload);
  const { ai } = ensureFirebaseRuntime();

  const resolvedMode =
    params.forceMode === 'ONLY_IN_CLOUD'
      ? InferenceMode.ONLY_IN_CLOUD
      : params.forceMode === 'ONLY_ON_DEVICE' || !params.allowCloudFallback
        ? InferenceMode.ONLY_ON_DEVICE
        : InferenceMode.PREFER_ON_DEVICE;

  // Hard privacy guard: @firebase/ai skips ChromeAdapter when globalThis.LanguageModel
  // is absent, which would otherwise fall through to inCloudCall(). Never allow cloud
  // egress when the user opted out or requested ONLY_ON_DEVICE.
  if (resolvedMode === InferenceMode.ONLY_ON_DEVICE) {
    const readiness = await getDeviceModelReadiness();
    if (!readiness.promptApiPresent || !readiness.readyForOffline) {
      return {
        productTitle: sanitized.productTitle,
        merchantName: sanitized.merchantName,
        amountMinor: sanitized.totalMinor,
        currency: sanitized.currency,
        suggestedCategory: 'Shopping',
        confidence: 0,
        inferenceSource: 'MANUAL',
        sourceLabel: sanitized.totalMinor === null ? 'Manual total needed' : 'Total detected from checkout',
        modelName: null,
        needsManualTotal: sanitized.totalMinor === null,
        errorMessage: `On-device model unavailable (${readiness.availability}) and cloud fallback is disabled.`,
      };
    }
  }

  const responseSchema = Schema.object({
    properties: {
      productTitle: Schema.string(),
      merchantName: Schema.string(),
      amountMinor: Schema.integer({ nullable: true }),
      currency: Schema.string(),
      suggestedCategory: Schema.string(),
      confidence: Schema.number(),
    },
    optionalProperties: ['amountMinor'],
  });

  const model = getGenerativeModel(ai, {
    mode: resolvedMode,
    inCloudParams: {
      model: CLOUD_FALLBACK_MODEL,
      generationConfig: {
        temperature: 0.1,
        maxOutputTokens: 256,
        responseMimeType: 'application/json',
        responseSchema,
      },
    },
    onDeviceParams: {
      createOptions: checkoutLanguageOptions,
      promptOptions: {
        responseConstraint: {
          type: 'object',
          properties: {
            productTitle: { type: 'string' },
            merchantName: { type: 'string' },
            amountMinor: { type: ['integer', 'null'] },
            currency: { type: 'string' },
            suggestedCategory: { type: 'string' },
            confidence: { type: 'number' },
          },
          required: [
            'productTitle',
            'merchantName',
            'currency',
            'suggestedCategory',
            'confidence',
          ],
        },
      },
    },
  });

  const prompt = buildCheckoutPrompt(sanitized);

  try {
    const result = await model.generateContent(prompt);
    const response = result.response as unknown as {
      text: () => string;
      inferenceSource?: string;
      modelVersion?: string;
    };

    const rawSource = String(response.inferenceSource ?? '').toLowerCase();
    let inferenceSource: InferenceSource;
    let sourceLabel: string;
    let modelName: string | null;

    if (rawSource === FirebaseInferenceSource.ON_DEVICE || rawSource === 'on_device') {
      inferenceSource = 'ON_DEVICE';
      sourceLabel = 'On-device AI';
      modelName = 'gemini-nano';
    } else if (rawSource === FirebaseInferenceSource.IN_CLOUD || rawSource === 'in_cloud') {
      inferenceSource = 'IN_CLOUD';
      sourceLabel = resolvedMode === InferenceMode.ONLY_IN_CLOUD ? 'Cloud AI' : 'Cloud fallback';
      modelName = response.modelVersion || CLOUD_FALLBACK_MODEL;
    } else {
      // Never assume source without SDK reporting it
      throw new Error(
        `SDK response did not report inferenceSource (got ${String(response.inferenceSource)}).`
      );
    }

    const parsed = extractJsonObject(response.text());

    const currencyRaw =
      typeof parsed?.currency === 'string' && /^[A-Z]{3}$/i.test(parsed.currency.trim())
        ? normalizeCurrencyCode(parsed.currency)
        : sanitized.currency;

    let amountMinor: number | null = sanitized.totalMinor;
    const llmAmount =
      typeof parsed?.amountMinor === 'number' &&
      Number.isFinite(parsed.amountMinor) &&
      parsed.amountMinor >= 0
        ? Math.round(parsed.amountMinor)
        : null;

    // Validate the extracted order total:
    // 1. If the DOM deterministically extracted an exact total, prefer it over a mismatched
    //    or hallucinated LLM amount (prevents small on-device models from misreading digits).
    // 2. If DOM total was null, only accept llmAmount when its digits appear in the visible summary.
    if (sanitized.totalMinor !== null) {
      amountMinor = sanitized.totalMinor;
    } else if (llmAmount !== null) {
      const majorWhole = String(Math.floor(llmAmount / 100));
      const majorExact = (llmAmount / 100).toFixed(2);
      const summaryNormalized = sanitized.visibleSummaryText.replace(/,/g, '');
      const appearsInSummary =
        summaryNormalized.includes(majorExact) ||
        summaryNormalized.includes(majorWhole);
      const confidenceVal =
        typeof parsed?.confidence === 'number' ? parsed.confidence : 0;
      amountMinor = appearsInSummary && confidenceVal >= 0.6 ? llmAmount : null;
    }

    const rawCategory =
      typeof parsed?.suggestedCategory === 'string'
        ? parsed.suggestedCategory.trim()
        : 'Shopping';
    const suggestedCategory = VALID_CATEGORIES.has(rawCategory)
      ? rawCategory
      : 'Shopping';

    const confidence =
      typeof parsed?.confidence === 'number' &&
      Number.isFinite(parsed.confidence)
        ? Math.max(0, Math.min(1, parsed.confidence))
        : amountMinor !== null
          ? 0.85
          : 0.3;

    return {
      productTitle:
        needsSearchProduct(sanitized.productTitle) && typeof parsed?.productTitle === 'string' && parsed.productTitle.trim()
          ? parsed.productTitle.trim().slice(0, 160)
          : sanitized.productTitle,
      merchantName:
        typeof parsed?.merchantName === 'string' && parsed.merchantName.trim()
          ? parsed.merchantName.trim().slice(0, 80)
          : sanitized.merchantName,
      amountMinor,
      currency: currencyRaw,
      suggestedCategory,
      confidence,
      inferenceSource,
      sourceLabel,
      modelName,
      fallbackReason: inferenceSource === 'IN_CLOUD' && resolvedMode === InferenceMode.PREFER_ON_DEVICE
        ? 'The on-device check could not be completed.'
        : undefined,
      needsManualTotal: amountMinor === null,
    };
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return {
      productTitle: sanitized.productTitle,
      merchantName: sanitized.merchantName,
      amountMinor: sanitized.totalMinor,
      currency: sanitized.currency,
      suggestedCategory: 'Shopping',
      confidence: 0,
      inferenceSource: 'MANUAL',
      sourceLabel: sanitized.totalMinor === null ? 'Manual total needed' : 'Total detected from checkout',
      modelName: null,
      needsManualTotal: true,
      errorMessage: message,
    };
  }
}

export async function findCheaperOptionsWithSearch(params: {
  productTitle: string;
  currency: string;
  currentAmountMinor: number | null;
}): Promise<OnlineAlternativesResult> {
  const safeTitle = params.productTitle.replace(/[^\p{L}\p{N}\p{M}\s\-.,()/+&]/gu, '').replace(/\s+/g, ' ').trim().slice(0, 140);
  const currency = normalizeCurrencyCode(params.currency);
  const request = { productTitle: safeTitle, currency, amountMinor: params.currentAmountMinor };
  const reference = request.amountMinor === null ? null : formatMinorUnits(request.amountMinor, currency);
  const query = `Cheaper alternatives or lower prices for "${safeTitle}"${reference ? ` compared to ${reference}` : ''}`;

  try {
    const { ai } = ensureFirebaseRuntime();
    const model = getGenerativeModel(ai, {
      model: SEARCH_GROUNDING_MODEL,
      tools: [{ googleSearch: {} }],
      generationConfig: {
        temperature: 0.2,
        maxOutputTokens: 1024,
      },
    });

    const prompt = [
      `Use Google Search to find up to 3 ${reference ? 'lower-priced' : 'matching'} listings for this exact product: ${safeTitle}.`,
      `${reference ? `Compare to the current item price of ${reference}.` : `Find listings priced in ${currency}.`}${currency === 'GHS' ? ' Prefer sellers that ship within Ghana.' : ''}`,
      'Match the model, variant and intended user when stated. Only include specific listings whose own product page confirms the price. Cite that product page in the same block, not a store homepage or category page. Note any delivery cost separately.',
      'Use three lines per listing: "### Store — product", "Price: amount with currency", and "Note: one short sentence". If there are no verified matches, say so in one sentence.',
    ].join('\n');

    const result = await model.generateContent(prompt);
    const response = result.response;
    const summaryText = response.text();
    const candidate = response.candidates?.[0];
    const groundingMetadata = candidate?.groundingMetadata;
    const searchSuggestionsHtml =
      groundingMetadata?.searchEntryPoint?.renderedContent ?? null;

    const chunks = (groundingMetadata?.groundingChunks ?? []).map(({ web }): SearchSourceLink | null =>
      web?.uri ? { title: web.title || web.uri, uri: web.uri } : null);
    const sources = chunks.filter((source): source is SearchSourceLink => source !== null);
    const citations: SearchCitation[] = (groundingMetadata?.groundingSupports ?? []).flatMap((support) => {
      const segment = support.segment;
      if (!segment) return [];
      const part = candidate?.content?.parts[segment.partIndex ?? 0]?.text;
      const text = segment.text || (part && new TextDecoder().decode(
        new TextEncoder().encode(part).subarray(segment.startIndex ?? 0, segment.endIndex)
      ));
      if (!text) return [];
      return (support.groundingChunkIndices ?? []).flatMap((index) => {
        const source = chunks[index];
        return source ? [{ text, source }] : [];
      });
    });

    return {
      query,
      request,
      summaryText,
      sources,
      citations,
      searchSuggestionsHtml,
      inferenceSource: 'ONLINE_SEARCH',
      sourceLabel: 'Online search',
      modelName: SEARCH_GROUNDING_MODEL,
    };
  } catch (err) {
    const rawMsg = err instanceof Error ? err.message : String(err);
    const friendlyError = rawMsg.includes('[429')
      ? 'Google Search grounding quota is unavailable on the Spark free tier. Tap Retry after enabling Blaze billing.'
      : 'Online search is temporarily unavailable. Please tap Retry.';
    return {
      query,
      request,
      summaryText: '',
      sources: [],
      searchSuggestionsHtml: null,
      inferenceSource: 'ONLINE_SEARCH',
      sourceLabel: 'Online search',
      modelName: SEARCH_GROUNDING_MODEL,
      errorMessage: friendlyError,
    };
  }
}
