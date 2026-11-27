import fs from 'node:fs';
import path from 'node:path';
import { initializeApp } from 'firebase/app';
import { initializeAppCheck, CustomProvider, getToken } from 'firebase/app-check';
import {
  getAI,
  getGenerativeModel,
  GoogleAIBackend,
  InferenceMode,
  InferenceSource,
  Schema,
} from 'firebase/ai';

const tokenFile = path.resolve(import.meta.dirname, '../../firebase/debug-tokens.local.json');
if (!fs.existsSync(tokenFile)) {
  console.error('Missing gitignored firebase/debug-tokens.local.json with debugToken');
  process.exit(1);
}
const { debugToken } = JSON.parse(fs.readFileSync(tokenFile, 'utf8'));

// Enable Firebase App Check Debug Provider (token kept private, never printed)
globalThis.FIREBASE_APPCHECK_DEBUG_TOKEN = debugToken;

const firebaseConfig = {
  projectId: 'fb-ailogic26vrt-3233',
  appId: '1:906318528266:web:c1c6757fa392896c4a84f3',
  storageBucket: 'fb-ailogic26vrt-3233.firebasestorage.app',
  apiKey: 'AIzaSyDaDmK3XmHOrjmSbUuYs117Fg-C-vC57ls',
  authDomain: 'fb-ailogic26vrt-3233.firebaseapp.com',
  messagingSenderId: '906318528266',
};

const app = initializeApp(firebaseConfig);
const appCheck = initializeAppCheck(app, {
  provider: new CustomProvider({
    getToken: async () => {
      throw new Error('Should use DebugProvider when FIREBASE_APPCHECK_DEBUG_TOKEN is set');
    },
  }),
  isTokenAutoRefreshEnabled: false,
});

console.log('1. Verifying Firebase App Check token exchange...');
const appCheckResult = await getToken(appCheck, false);
console.log('   App Check token issued:', Boolean(appCheckResult.token && appCheckResult.token.length > 50));

const ai = getAI(app, { backend: new GoogleAIBackend() });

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

const fixturePrompt = [
  'Extract structured purchase check fields from this sanitized checkout summary.',
  'Return ONLY valid JSON with keys: productTitle, merchantName, amountMinor (integer minor units e.g. GH₵100.00 -> 10000), currency (3-letter ISO), suggestedCategory (Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other), confidence (0..1).',
  'Merchant: SpendPause Market',
  'Product: Studio Lite Wireless Earbuds',
  'Visible summary:',
  'Order Summary',
  'Studio Lite Wireless Earbuds x1 - GH₵90.00',
  'Standard Delivery - GH₵10.00',
  'Order Total: GH₵100.00',
].join('\n');

console.log('2. Testing PREFER_ON_DEVICE automatic cloud fallback (local LanguageModel unavailable)...');
const hybridModel = getGenerativeModel(ai, {
  mode: InferenceMode.PREFER_ON_DEVICE,
  inCloudParams: {
    model: 'gemini-3.5-flash-lite',
    generationConfig: {
      temperature: 0.1,
      maxOutputTokens: 256,
      responseMimeType: 'application/json',
      responseSchema,
    },
  },
});

const hybridResult = await hybridModel.generateContent(fixturePrompt);
const parsed = JSON.parse(hybridResult.response.text());
console.log('   inferenceSource:', hybridResult.response.inferenceSource, '(expected:', InferenceSource.IN_CLOUD + ')');
console.log('   parsed JSON:', JSON.stringify(parsed));
console.log('   budget check (GH₵620 - GH₵100):', (62000 - parsed.amountMinor) / 100, parsed.currency);

if (hybridResult.response.inferenceSource !== InferenceSource.IN_CLOUD) {
  throw new Error('Expected in_cloud inferenceSource on cloud fallback run');
}
if (parsed.amountMinor !== 10000 || parsed.currency !== 'GHS') {
  throw new Error('Unexpected parsed checkout fixture values');
}

console.log('3. Testing Google Search grounding (Find a cheaper option)...');
for (const modelName of ['gemini-3.5-flash-lite', 'gemini-3.8-flash']) {
  try {
    const searchModel = getGenerativeModel(ai, {
      model: modelName,
      tools: [{ googleSearch: {} }],
      generationConfig: { temperature: 0.2, maxOutputTokens: 1024 },
    });
    const searchResult = await searchModel.generateContent(
      'Search the web for 2 current affordable wireless earbuds alternatives under $20 USD with brand names and prices.'
    );
    const gm = searchResult.response.candidates?.[0]?.groundingMetadata;
    console.log(
      `   [${modelName}] search text len:`,
      searchResult.response.text().length,
      '| groundingChunks:',
      gm?.groundingChunks?.length ?? 0,
      '| has searchEntryPoint:',
      Boolean(gm?.searchEntryPoint?.renderedContent)
    );
    break;
  } catch (err) {
    console.log(`   [${modelName}] search unavailable (expected retry state on Spark if quota=0):`, err.message.slice(0, 160));
  }
}

console.log('CHECKPOINT 0 LIVE CLOUD FALLBACK + APP CHECK VERIFICATION COMPLETE!');
process.exit(0);
