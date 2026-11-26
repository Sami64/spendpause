import { detectCheckoutFromDocument, type DetectedCheckout } from '../core/checkoutDetector';
import { formatMinorUnits, parseCurrencyAmountToMinor } from '../core/money';
import type { BudgetImpactProjection, ParsedPurchaseCheck } from '../core/types';

const CARD_HOST_ID = 'spendpause-checkout-card-host';

let lastCheckedFingerprint: string | null = null;
let dismissedForFingerprint: string | null = null;
let pendingDebounceTimer: number | null = null;
let lastParsedCheck: ParsedPurchaseCheck | null = null;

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

function createCardHost(anchorElement: HTMLElement | null): HTMLElement {
  const existing = document.getElementById(CARD_HOST_ID);
  if (existing) return existing;

  const host = document.createElement('div');
  host.id = CARD_HOST_ID;
  host.setAttribute('data-spendpause-widget', 'true');

  if (anchorElement && anchorElement.isConnected && anchorElement.parentElement) {
    anchorElement.insertAdjacentElement('afterend', host);
  } else {
    // Floating card stays above React/overflow:hidden layouts and out of payment fields
    host.style.position = 'fixed';
    host.style.bottom = '20px';
    host.style.right = '20px';
    host.style.zIndex = '2147483645';
    host.style.maxWidth = '370px';
    document.body.appendChild(host);
  }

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
  parsed?: ParsedPurchaseCheck;
  impact?: BudgetImpactProjection | null;
  statusBanner?: string | null;
  fingerprint: string;
}): void {
  requestAnimationFrame(() => {
    const host = createCardHost(params.anchorElement);
    const shadow = host.shadowRoot ?? host.attachShadow({ mode: 'open' });

    const styles = `
      :host { all: initial; display: block; margin-top: 12px; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
      .sp-card {
        background: #ffffff;
        border: 1px solid #cbd5e1;
        border-left: 4px solid #0f766e;
        border-radius: 12px;
        box-shadow: 0 12px 32px rgba(15, 23, 42, 0.16);
        padding: 14px 16px;
        color: #0f172a;
        max-width: 370px;
      }
      .sp-header { display: flex; justify-content: space-between; align-items: center; gap: 8px; margin-bottom: 8px; }
      .sp-brand { display: flex; align-items: center; gap: 6px; font-weight: 700; font-size: 14px; color: #0f766e; }
      .sp-badge {
        font-size: 11px; font-weight: 600; padding: 2px 8px; border-radius: 999px;
        background: #ccfbf1; color: #115e59;
      }
      .sp-badge.cloud { background: #dbeafe; color: #1e40af; }
      .sp-badge.manual { background: #fef3c7; color: #92400e; }
      .sp-close { background: none; border: none; color: #64748b; cursor: pointer; font-size: 18px; line-height: 1; padding: 2px 4px; }
      .sp-item { font-size: 13px; color: #334155; margin-bottom: 6px; }
      .sp-impact { font-size: 18px; font-weight: 700; color: #0f172a; margin: 4px 0; }
      .sp-impact.warn { color: #b91c1c; }
      .sp-sub { font-size: 12px; color: #475569; margin-bottom: 8px; line-height: 1.4; }
      .sp-alert {
        font-size: 12px; background: #fffbeb; border: 1px solid #fde68a; color: #92400e;
        border-radius: 8px; padding: 8px 10px; margin: 8px 0;
      }
      .sp-alert.danger { background: #fef2f2; border-color: #fecaca; color: #991b1b; }
      .sp-alert.ok { background: #ecfdf5; border-color: #a7f3d0; color: #065f46; }
      .sp-manual-row { display: flex; gap: 6px; margin: 8px 0; }
      .sp-input {
        flex: 1; border: 1px solid #cbd5e1; border-radius: 8px; padding: 6px 10px; font-size: 13px;
      }
      .sp-actions { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 10px; }
      .sp-btn {
        border-radius: 8px; font-size: 12px; font-weight: 600; padding: 8px 12px; cursor: pointer; border: 1px solid transparent;
      }
      .sp-btn-primary { background: #0f766e; color: #ffffff; }
      .sp-btn-secondary { background: #f1f5f9; color: #0f172a; border-color: #cbd5e1; }
      .sp-btn-ghost { background: transparent; color: #0f766e; border-color: #99f6e4; }
      .sp-meta { font-size: 11px; color: #64748b; margin-top: 8px; }
    `;

    if (params.loading) {
      shadow.innerHTML = `
        <style>${styles}</style>
        <div class="sp-card" role="region" aria-label="SpendPause budget check">
          <div class="sp-header">
            <div class="sp-brand">SpendPause</div>
            <span class="sp-badge">Checking…</span>
          </div>
          <div class="sp-sub">Checking this order against your synced budget summary…</div>
        </div>
      `;
      return;
    }

    const parsed = params.parsed;
    const impact = params.impact;
    if (!parsed) return;

    const badgeClass =
      parsed.inferenceSource === 'IN_CLOUD'
        ? 'sp-badge cloud'
        : parsed.inferenceSource === 'MANUAL'
          ? 'sp-badge manual'
          : 'sp-badge';

    let impactHeadline = '';
    if (parsed.needsManualTotal || parsed.amountMinor === null) {
      impactHeadline = `<div class="sp-impact">Enter total to check impact</div>`;
    } else if (impact?.hasBudgetSummary && impact.projectedAfterPurchaseMinor !== null) {
      const warnClass = impact.projectedAfterPurchaseMinor < 0 ? ' warn' : '';
      impactHeadline = `<div class="sp-impact${warnClass}">${escapeHtml(
        formatMinorUnits(impact.projectedAfterPurchaseMinor, impact.currency)
      )} after purchase</div>`;
    } else if (impact?.sharingRevoked) {
      impactHeadline = `<div class="sp-impact">Budget sharing is off</div>`;
    } else {
      impactHeadline = `<div class="sp-impact">${escapeHtml(
        formatMinorUnits(parsed.amountMinor, parsed.currency)
      )} checkout</div>`;
    }

    const categoryAlert = impact?.matchedCategory
      ? impact.matchedCategory.overLimitByMinor > 0
        ? `<div class="sp-alert danger">${escapeHtml(
            impact.matchedCategory.name
          )}: projects <strong>${escapeHtml(
            formatMinorUnits(impact.matchedCategory.overLimitByMinor, impact.currency)
          )} over</strong> your ${escapeHtml(
            formatMinorUnits(impact.matchedCategory.limitMinor, impact.currency)
          )} ${impact.matchedCategory.period} limit.</div>`
        : `<div class="sp-sub">${escapeHtml(
            impact.matchedCategory.name
          )} limit: ${escapeHtml(
            formatMinorUnits(impact.matchedCategory.remainingAfterMinor, impact.currency)
          )} remaining after this purchase.</div>`
      : '';

    const staleOrMissingBanner = impact?.staleReason
      ? `<div class="sp-alert">${escapeHtml(impact.staleReason)}</div>`
      : '';

    const statusBanner = params.statusBanner
      ? `<div class="sp-alert ok">${escapeHtml(params.statusBanner)}</div>`
      : '';

    const manualBox = parsed.needsManualTotal
      ? `
        <div class="sp-sub">Order total looks uncertain. Enter the exact total to check your budget:</div>
        <div class="sp-manual-row">
          <input class="sp-input" id="sp-manual-total" type="text" placeholder="e.g. GH₵100.00" />
          <button class="sp-btn sp-btn-primary" id="sp-apply-manual">Calculate</button>
        </div>
      `
      : '';

    const updatedMeta = impact?.lastUpdatedAt
      ? `Budget updated ${escapeHtml(new Date(impact.lastUpdatedAt).toLocaleString())}`
      : 'Open SpendPause side panel to pair mobile budget summary';

    shadow.innerHTML = `
      <style>${styles}</style>
      <div class="sp-card" role="region" aria-label="SpendPause budget check">
        <div class="sp-header">
          <div class="sp-brand">SpendPause</div>
          <div style="display:flex;align-items:center;gap:6px;">
            <span class="${badgeClass}" data-testid="inference-source">${escapeHtml(parsed.sourceLabel)}</span>
            <button class="sp-close" id="sp-dismiss" aria-label="Dismiss SpendPause card">×</button>
          </div>
        </div>
        <div class="sp-item">
          <strong>${escapeHtml(parsed.productTitle)}</strong>
          ${parsed.amountMinor !== null ? ` · ${escapeHtml(formatMinorUnits(parsed.amountMinor, parsed.currency))}` : ''}
          · ${escapeHtml(parsed.suggestedCategory)}
        </div>
        ${impactHeadline}
        ${categoryAlert}
        ${staleOrMissingBanner}
        ${statusBanner}
        ${manualBox}
        <div class="sp-actions">
          <button class="sp-btn sp-btn-primary" id="sp-wait-24h">Wait 24 hours</button>
          <button class="sp-btn sp-btn-secondary" id="sp-continue">Continue</button>
          <button class="sp-btn sp-btn-ghost" id="sp-cheaper">Find a cheaper option</button>
        </div>
        <div class="sp-meta">${updatedMeta}</div>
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

    shadow.getElementById('sp-apply-manual')?.addEventListener('click', async () => {
      const input = shadow.getElementById('sp-manual-total') as HTMLInputElement | null;
      const parsedManual = parseCurrencyAmountToMinor(
        input?.value ?? '',
        parsed.currency
      );
      if (!parsedManual) return;

      const response = await safeSendMessage({
        type: 'RECALCULATE_MANUAL_TOTAL',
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
        };
        lastParsedCheck = updatedParsed;
        renderCard({
          anchorElement: params.anchorElement,
          parsed: updatedParsed,
          impact: response.impact,
          fingerprint: params.fingerprint,
        });
      }
    });

    shadow.getElementById('sp-wait-24h')?.addEventListener('click', async () => {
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
          anchorElement: params.anchorElement,
          parsed: current,
          impact,
          fingerprint: params.fingerprint,
          statusBanner: response.synced
            ? 'Saved for 24-hour review on your phone. Your tracked balance is unchanged.'
            : 'Saved locally for 24-hour review (will sync when signed in). Balance unchanged.',
        });
      }
    });

    shadow.getElementById('sp-cheaper')?.addEventListener('click', async () => {
      const current = lastParsedCheck ?? parsed;
      renderCard({
        anchorElement: params.anchorElement,
        parsed: current,
        impact,
        fingerprint: params.fingerprint,
        statusBanner: 'Searching online alternatives… Open SpendPause side panel to view sources.',
      });

      await safeSendMessage({
        type: 'FIND_CHEAPER_OPTION',
        productTitle: current.productTitle,
        currency: current.currency,
        amountMinor: current.amountMinor ?? 0,
      });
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

  const origin = window.location.origin;
  const permissionRes = await safeSendMessage({ type: 'GET_STORE_ENABLED', origin });

  if (!permissionRes?.ok || !permissionRes.enabled) {
    removeCard();
    return;
  }

  let detected: DetectedCheckout | null = null;
  try {
    detected = detectCheckoutFromDocument(document, window.location.href);
  } catch {
    return;
  }

  if (!detected) {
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

  lastCheckedFingerprint = detected.fingerprint;
  renderCard({
    anchorElement: detected.anchorElement,
    loading: true,
    fingerprint: detected.fingerprint,
  });

  const result = await safeSendMessage({
    type: 'CHECK_PURCHASE',
    payload: detected.payload,
    pageUrl: window.location.href,
  });

  if (!result?.ok) {
    return;
  }

  const parsed: ParsedPurchaseCheck = {
    ...result.parsed,
    needsManualTotal: detected.needsManualTotal || result.parsed.needsManualTotal,
  };
  lastParsedCheck = parsed;

  renderCard({
    anchorElement: detected.anchorElement,
    parsed,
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

const spWin = window as unknown as {
  __SPENDPAUSE_EVALUATE__?: (force?: boolean) => Promise<void>;
};

if (!spWin.__SPENDPAUSE_EVALUATE__) {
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

void spWin.__SPENDPAUSE_EVALUATE__(true);
