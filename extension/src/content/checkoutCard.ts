import { checkoutAiMode, checkoutModelLabel } from '../core/checkoutAiPresentation';
import { detectCheckoutFromDocument, type DetectedCheckout } from '../core/checkoutDetector';
import { formatMinorUnits, parseCurrencyAmountToMinor } from '../core/money';
import type { BudgetImpactProjection, CheckoutLineItem, ParsedPurchaseCheck } from '../core/types';

const CARD_HOST_ID = 'spendpause-checkout-card-host';

let manualPageUrl: string | null = null;
let activeCheck = 0;
let lastCheckedFingerprint: string | null = null;
let dismissedForFingerprint: string | null = null;
let pendingDebounceTimer: number | null = null;
let appearance = 'system';
let lastParsedCheck: ParsedPurchaseCheck | null = null;
let embeddedCheckoutUrl: string | null = null;

async function safeSendMessage(message: Record<string, unknown>): Promise<any> {
  try {
    if (typeof chrome === 'undefined' || !chrome.runtime?.id) {
      return null;
    }
    return await chrome.runtime.sendMessage(message);
  } catch {
    return null;
  }
}

function createCardHost(): HTMLElement {
  const existing = document.getElementById(CARD_HOST_ID);
  if (existing) return existing;

  const host = document.createElement('div');
  host.id = CARD_HOST_ID;
  host.setAttribute('data-spendpause-widget', 'true');
  host.dataset.appearance = appearance;
  Object.assign(host.style, {
    position: 'fixed',
    bottom: 'max(16px, env(safe-area-inset-bottom))',
    right: 'max(16px, env(safe-area-inset-right))',
    zIndex: '2147483645',
    width: 'min(360px, calc(100vw - 32px))',
    maxHeight: 'calc(100dvh - 32px)',
    overflowY: 'auto',
  });
  document.documentElement.appendChild(host);
  return host;
}

function removeCard(): void {
  const existing = document.getElementById(CARD_HOST_ID);
  if (existing) existing.remove();
}

function escapeHtml(str: string): string {
  return str
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

function renderCard(params: {
  anchorElement: HTMLElement | null;
  loading?: boolean;
  checkFailed?: boolean;
  allowsCloud?: boolean;
  parsed?: ParsedPurchaseCheck;
  impact?: BudgetImpactProjection | null;
  statusBanner?: string | null;
  paused?: boolean;
  items?: CheckoutLineItem[];
  fingerprint: string;
}): void {
  requestAnimationFrame(() => {
    const host = createCardHost();
    const shadow = host.shadowRoot ?? host.attachShadow({ mode: 'open' });

    const styles = `
      :host {
        all: initial;
        display: block;
        margin-block-start: 12px;
        color-scheme: light;
        font: 14px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif;
        --surface: #fffefc;
        --ink: #0a2228;
        --muted: #50615b;
        --rule: #dde4dd;
        --outline: #76867d;
        --green: #087746;
        --on-green: #fff;
        --tint: #e4f0e8;
        --danger: #ad2c2c;
        --notice: #82480d;
      }
      @media (prefers-color-scheme: dark) {
        :host(:not([data-appearance="light"])) {
          color-scheme: dark;
          --surface: #1a231f; --ink: #f1f5f0; --muted: #b7c5bc; --rule: #37473f;
          --outline: #82958a; --green: #79d6a4; --on-green: #09291a; --tint: #233f30;
          --danger: #ffaaaa; --notice: #f1ce8b;
        }
      }
      :host([data-appearance="dark"]) {
        color-scheme: dark;
        --surface: #1a231f; --ink: #f1f5f0; --muted: #b7c5bc; --rule: #37473f;
        --outline: #82958a; --green: #79d6a4; --on-green: #09291a; --tint: #233f30;
        --danger: #ffaaaa; --notice: #f1ce8b;
      }
      * { box-sizing: border-box; }
      p { margin: 0; overflow-wrap: anywhere; }
      .sp-card {
        background: var(--surface); color: var(--ink); border: 1px solid var(--rule);
        border-radius: 18px; padding: 12px 14px 14px; max-width: 360px;
      }
      .sp-card.floating { box-shadow: 0 10px 30px #0a22282b; }
      .sp-header { display: flex; justify-content: space-between; align-items: center; gap: 8px; margin-block-end: 8px; }
      .sp-brand { display: inline-flex; align-items: center; gap: 7px; font-weight: 750; letter-spacing: -.025em; }
      .sp-brand em { color: var(--green); font-style: normal; }
      .sp-mark { position: relative; display: inline-block; width: 24px; height: 16px; flex: none; }
      .sp-mark::before {
        content: ""; position: absolute; inset: 1px 6px 2px 0; border-radius: 4px;
        background: linear-gradient(var(--surface), var(--surface)) 3px 4px / 8px 1.5px no-repeat var(--ink);
      }
      .sp-mark::after {
        content: ""; position: absolute; inset: 3px 0 0 auto; width: 13px; border-radius: 50%;
        border: 1px solid var(--surface);
        background: repeating-linear-gradient(90deg, var(--on-green) 0 1.5px, transparent 1.5px 3px) center / 4.5px 6px no-repeat var(--green);
      }
      .sp-close {
        color: var(--muted); background: transparent; border: 0; border-radius: 8px;
        width: 40px; height: 40px; font-size: 21px; line-height: 1; cursor: pointer;
      }
      .sp-close:hover, .sp-btn-ghost:hover { background: var(--tint); }
      .sp-item { margin-block-end: 8px; font-weight: 620; }
      .sp-metric { background: var(--tint); border-radius: 12px; padding: 10px 12px; }
      .sp-impact {
        color: var(--ink); font-size: 27px; font-weight: 740; letter-spacing: -.04em;
        font-variant-numeric: tabular-nums; line-height: 1.12; margin-block: 2px;
      }
      .sp-sub, .sp-meta { color: var(--muted); font-size: 12px; line-height: 1.45; }
      .sp-meta { margin-block-start: 8px; }
      .sp-alert { color: var(--notice); font-size: 12px; margin-block-start: 8px; }
      .sp-alert.ok { color: var(--green); }
      .warn, .sp-alert.danger { color: var(--danger); }
      .sp-actions { display: flex; flex-wrap: wrap; gap: 6px; margin-block-start: 10px; }
      .sp-btn {
        border-radius: 9px; font: inherit; font-size: 13px; font-weight: 660;
        min-height: 42px; padding: 6px 10px; cursor: pointer; border: 1px solid transparent;
      }
      .sp-btn-primary { background: var(--green); color: var(--on-green); }
      .sp-btn-secondary { background: var(--tint); color: var(--green); }
      .sp-btn-ghost { background: transparent; color: var(--green); }
      .sp-btn:disabled { opacity: .65; cursor: default; }
      .sp-btn-primary:hover:not(:disabled) { filter: brightness(.92); }
      :focus-visible { outline: 2px solid var(--green); outline-offset: 2px; }
      .sp-manual { display: grid; gap: 6px; margin-block-start: 8px; }
      .sp-manual-row { display: flex; flex-wrap: wrap; gap: 6px; }
      .sp-input {
        flex: 1 1 112px; min-width: 0; min-height: 42px; width: 100%;
        border: 1px solid var(--outline); border-radius: 9px;
        background: var(--surface); color: var(--ink); padding: 6px 8px; font: inherit;
      }
      .sp-input[aria-invalid="true"] { border-color: var(--danger); }
      .sp-feedback:empty { display: none; }
      @media (prefers-reduced-motion: no-preference) {
        .sp-card { animation: sp-arrive .16s ease-out both; }
        @keyframes sp-arrive { from { opacity: .6; translate: 0 3px; } }
      }
    `;

    const brand = '<div class="sp-brand"><span class="sp-mark" aria-hidden="true"></span><span>Spend<em>Pause</em></span></div>';
    const cardClass = host.style.position === 'fixed' ? 'sp-card floating' : 'sp-card';

    if (params.loading || params.checkFailed) {
      shadow.innerHTML = `
        <style>${styles}</style>
        <div class="${cardClass}" role="region" aria-label="SpendPause budget check">
          <div class="sp-header">${brand}</div>
          <p class="sp-sub">${escapeHtml(checkoutAiMode(params.allowsCloud === true))}</p>
          <p class="sp-sub" role="status">${params.checkFailed ? 'Couldn’t check this checkout.' : 'Checking this checkout…'}</p>
          ${params.checkFailed ? '<button type="button" class="sp-btn sp-btn-secondary" id="sp-retry">Try again</button>' : ''}
        </div>
      `;
      shadow.getElementById('sp-retry')?.addEventListener('click', () => void evaluateCurrentPage(true));
      return;
    }

    const parsed = params.parsed;
    const impact = params.impact;
    if (!parsed) return;

    const needsTotal = parsed.needsManualTotal || parsed.amountMinor === null;
    const total = parsed.amountMinor === null ? '' : formatMinorUnits(parsed.amountMinor, parsed.currency);
    const remaining = impact?.projectedAfterBillsAndPurchaseMinor;
    const remainingBalance = impact && remaining != null ? formatMinorUnits(remaining, impact.currency) : '';
    const limit = impact?.matchedCategory;
    const note = impact?.sharingRevoked
      ? 'Budget sharing is off on your phone.'
      : !impact?.hasBudgetSummary && !needsTotal
        ? 'Pair your phone in SpendPause to see what’s left after checkout.'
        : impact?.staleReason;
    const paused = Boolean(params.paused);
    const model = checkoutModelLabel(parsed);

    shadow.innerHTML = `
      <style>${styles}</style>
      <div class="${cardClass}" role="region" aria-label="SpendPause budget check">
        <div class="sp-header">
          ${brand}
          <button type="button" class="sp-close" id="sp-dismiss" aria-label="Dismiss SpendPause card">×</button>
        </div>
        <p class="sp-item">${escapeHtml(parsed.productTitle)}</p>
        ${needsTotal ? `
          <form class="sp-manual" id="sp-total-form">
            <label for="sp-manual-total">Confirm checkout total</label>
            <div class="sp-manual-row">
              <input class="sp-input" id="sp-manual-total" name="total" type="text" inputmode="decimal" value="${escapeHtml(total)}" required />
              <button class="sp-btn sp-btn-primary" type="submit">Confirm total</button>
            </div>
          </form>` : `
          <div class="sp-metric">
            <p class="sp-sub">${parsed.cartSubtotal ? 'Cart subtotal · before tax and fees' : 'Checkout total'}</p>
            <p class="sp-impact">${escapeHtml(total)}</p>
            ${impact?.conversionEstimated ? `<p class="sp-sub">Estimated in ${escapeHtml(impact.currency)} · ${escapeHtml(formatMinorUnits(impact.purchaseAmountMinor, impact.currency))}</p>` : ''}
            ${remainingBalance ? `<p class="sp-sub">${parsed.cartSubtotal ? 'Estimated after subtotal and bills' : 'After purchase and tracked bills'} <strong class="${(remaining ?? 0) < 0 ? 'warn' : ''}">${escapeHtml(remainingBalance)}</strong></p>` : ''}
          </div>`}
        ${!needsTotal && limit ? `<p class="sp-alert ${limit.overLimitByMinor > 0 ? 'danger' : 'ok'}">
          ${escapeHtml(formatMinorUnits(Math.abs(limit.remainingAfterMinor), impact!.currency))}
          ${limit.overLimitByMinor > 0 ? 'over' : 'left in'} your ${escapeHtml(limit.name)} limit
        </p>` : ''}
        ${note && !needsTotal ? `<p class="sp-alert">${escapeHtml(note)}</p>` : ''}
        <p id="sp-feedback" role="status" class="sp-alert sp-feedback">${escapeHtml(params.statusBanner ?? '')}</p>
        ${needsTotal ? '' : `<div class="sp-actions">
          ${parsed.cartSubtotal ? '' : `<button type="button" class="sp-btn sp-btn-primary" id="sp-wait-24h" ${paused ? 'disabled' : ''}>${paused ? 'Paused' : 'Wait 24 hours'}</button>`}
          <button type="button" class="sp-btn sp-btn-secondary" id="sp-continue">Continue</button>
          <button type="button" class="sp-btn sp-btn-ghost" id="sp-cheaper">Find lower prices</button>
        </div>`}
        <p class="sp-meta" data-testid="inference-source">
          <strong>${escapeHtml(parsed.sourceLabel)}</strong>
          ${model ? `<br>${escapeHtml(model)}` : ''}
          ${model && parsed.fallbackReason ? `<br>${escapeHtml(parsed.fallbackReason)}` : ''}
        </p>
      </div>
    `;

    shadow.getElementById('sp-dismiss')?.addEventListener('click', () => {
      dismissedForFingerprint = params.fingerprint;
      removeCard();
    });

    shadow.getElementById('sp-continue')?.addEventListener('click', () => {
      dismissedForFingerprint = params.fingerprint;
      removeCard();
    });

    const feedback = shadow.getElementById('sp-feedback');
    shadow.getElementById('sp-total-form')?.addEventListener('submit', async (event) => {
      event.preventDefault();
      const input = shadow.getElementById('sp-manual-total') as HTMLInputElement | null;
      const parsedManual = parseCurrencyAmountToMinor(
        input?.value ?? '',
        parsed.currency
      );
      if (!parsedManual || parsedManual.amountMinor <= 0) {
        if (feedback) feedback.textContent = 'Enter a checkout total greater than zero.';
        input?.setAttribute('aria-invalid', 'true');
        input?.focus();
        return;
      }

      const response = await safeSendMessage({
        type: 'RECALCULATE_MANUAL_TOTAL',
        pageUrl: window.location.href,
        amountMinor: parsedManual.amountMinor,
        currency: parsedManual.currency,
        suggestedCategory: parsed.suggestedCategory,
      });

      if (response?.ok) {
        const updatedParsed: ParsedPurchaseCheck = {
          ...parsed,
          amountMinor: parsedManual.amountMinor,
          currency: parsedManual.currency,
          needsManualTotal: false,
          inferenceSource: 'MANUAL',
          sourceLabel: 'Entered manually',
          modelName: null,
          fallbackReason: undefined,
        };
        lastParsedCheck = updatedParsed;
        renderCard({
          items: params.items,
          anchorElement: params.anchorElement,
          parsed: updatedParsed,
          impact: response.impact,
          fingerprint: params.fingerprint,
        });
      } else if (feedback) {
        feedback.textContent = 'Couldn’t check the total. Try again.';
      }
    });

    const wait = shadow.querySelector<HTMLButtonElement>('#sp-wait-24h');
    wait?.addEventListener('click', async () => {
      wait.disabled = true;
      const current = lastParsedCheck ?? parsed;
      const response = await safeSendMessage({
        type: 'PAUSE_ITEM_24H',
        title: current.productTitle,
        merchant: current.merchantName,
        amountMinor: current.amountMinor ?? 0,
        currency: current.currency,
        category: current.suggestedCategory,
        inferenceSource: current.inferenceSource,
        modelName: current.modelName,
        productUrl: window.location.href,
      });

      if (response?.ok) {
        renderCard({
          items: params.items,
          anchorElement: params.anchorElement,
          parsed: current,
          impact,
          fingerprint: params.fingerprint,
          paused: true,
          statusBanner: response.synced ? 'Synced to SpendPause. Open Paused purchases on your phone.' : 'Paused in Chrome · Waiting to sync to your phone.',
        });
      } else {
        wait.disabled = false;
        if (feedback) feedback.textContent = 'Couldn’t pause this purchase. Try again.';
      }
    });

    const search = shadow.querySelector<HTMLButtonElement>('#sp-cheaper');
    search?.addEventListener('click', async () => {
      const current = lastParsedCheck ?? parsed;
      search.disabled = true;
      if (feedback) feedback.textContent = 'Looking for lower prices…';
      const response = await safeSendMessage({
        type: 'FIND_CHEAPER_OPTION',
        productTitle: current.productTitle,
        currency: current.currency,
        amountMinor: current.amountMinor,
        items: params.items,
      });
      if (feedback) {
        feedback.textContent = response?.chooseItem ? 'Pick an item in SpendPause.' : response?.needsProduct
          ? 'Add the product name in SpendPause.'
          : response?.searchResult?.errorMessage ?? (response?.ok
            ? 'See price search results in the SpendPause side panel.'
            : 'Couldn’t search for prices. Try again.');
      }
      search.disabled = false;
    });
  });
}

async function evaluateCurrentPage(force = false): Promise<void> {
  if (
    window.location.protocol !== 'http:' &&
    window.location.protocol !== 'https:'
  ) {
    return;
  }
  if (typeof chrome === 'undefined' || !chrome.runtime?.id) {
    return;
  }

  const pageUrl = window.location.href;
  if (force) manualPageUrl = pageUrl;
  const origin = window.location.origin;
  const permissionRes = await safeSendMessage({ type: 'GET_STORE_ENABLED', origin });

  if (!permissionRes?.ok || !permissionRes.enabled) {
    manualPageUrl = null;
    removeCard();
    return;
  }

  let detected: DetectedCheckout | null = null;
  try {
    detected = detectCheckoutFromDocument(document, pageUrl, force);
  } catch {
    return;
  }

  if (window.location.href !== pageUrl) return;

  if (embeddedCheckoutUrl !== pageUrl) embeddedCheckoutUrl = null;
  if (!detected) {
    if (embeddedCheckoutUrl === pageUrl) return;
    if (manualPageUrl === pageUrl) return;
    removeCard();
    lastCheckedFingerprint = null;
    return;
  }

  if (!force && dismissedForFingerprint === detected.fingerprint) {
    return;
  }

  if (!force && lastCheckedFingerprint === detected.fingerprint) {
    return;
  }

  const check = ++activeCheck;
  lastCheckedFingerprint = detected.fingerprint;
  if (window === window.top) renderCard({
    anchorElement: detected.anchorElement,
    loading: true,
    allowsCloud: permissionRes.cloudFallbackOptIn,
    fingerprint: detected.fingerprint,
  });

  const result = await safeSendMessage({
    type: 'CHECK_PURCHASE',
    payload: detected.payload,
    items: detected.items,
    fingerprint: detected.fingerprint,
    pageUrl,
    manual: force,
    cartSubtotal: detected.cartSubtotal,
  });

  if (check !== activeCheck || window.location.href !== pageUrl ||
      lastCheckedFingerprint !== detected.fingerprint) return;
  if (!result?.ok) {
    renderCard({
      anchorElement: detected.anchorElement,
      checkFailed: true,
      allowsCloud: permissionRes.cloudFallbackOptIn,
      fingerprint: detected.fingerprint,
    });
    return;
  }

  if (result.parsed.isCheckout === false && !force) {
    removeCard();
    return;
  }
  if (result.renderedInTopFrame) return;
  const parsed: ParsedPurchaseCheck = result.parsed;
  lastParsedCheck = parsed;

  renderCard({
    anchorElement: detected.anchorElement,
    parsed,
    items: detected.items,
    impact: result.impact ?? null,
    fingerprint: detected.fingerprint,
  });
}

function scheduleEvaluation(): void {
  if (pendingDebounceTimer !== null) {
    window.clearTimeout(pendingDebounceTimer);
  }
  pendingDebounceTimer = window.setTimeout(() => {
    pendingDebounceTimer = null;
    void evaluateCurrentPage(false);
  }, 350);
}

function applyAppearance(value: unknown): void {
  appearance = value === 'light' || value === 'dark' ? value : 'system';
  const host = document.getElementById(CARD_HOST_ID);
  if (host) host.dataset.appearance = appearance;
}

const spWin = window as unknown as {
  __SPENDPAUSE_EVALUATE__?: (force?: boolean) => Promise<void>;
};

if (!spWin.__SPENDPAUSE_EVALUATE__) {
  if (window === window.top) {
    chrome.runtime.onMessage.addListener((message, sender, respond) => {
      if (message?.type !== 'SHOW_EMBEDDED_CHECKOUT' ||
          sender.id !== chrome.runtime.id || message.url !== window.location.href) return;
      const fingerprint = String(message.fingerprint);
      embeddedCheckoutUrl = message.url;
      if (fingerprint !== dismissedForFingerprint) {
        lastParsedCheck = message.parsed;
        renderCard({ ...message, anchorElement: null, fingerprint });
      }
      respond({ ok: true });
    });
  }
  void chrome.storage.local.get('spendpause_appearance')
    .then((stored) => applyAppearance(stored.spendpause_appearance))
    .catch(() => {});
  chrome.storage.onChanged.addListener((changes, area) => {
    if (area === 'local' && changes.spendpause_appearance) {
      applyAppearance(changes.spendpause_appearance.newValue);
    }
  });
  const observer = new MutationObserver((mutations) => {
    if (typeof chrome === 'undefined' || !chrome.runtime?.id) {
      observer.disconnect();
      return;
    }
    const relevant = mutations.some((m) => {
      const target = m.target as HTMLElement | null;
      return !target?.closest?.(`#${CARD_HOST_ID}`);
    });
    if (relevant) {
      scheduleEvaluation();
    }
  });

  if (document.body) {
    observer.observe(document.body, {
      childList: true,
      subtree: true,
      characterData: true,
    });
  }

  spWin.__SPENDPAUSE_EVALUATE__ = async (force = false) => {
    if (force) {
      lastCheckedFingerprint = null;
      dismissedForFingerprint = null;
    }
    await evaluateCurrentPage(force);
  };
}

void spWin.__SPENDPAUSE_EVALUATE__();
