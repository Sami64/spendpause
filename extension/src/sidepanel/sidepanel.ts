import {
  analyzeCheckoutWithFirebaseAI,
  findCheaperOptionsWithSearch,
  getDeviceModelReadiness,
  prepareOnDeviceModel,
  verifyAppCheckToken,
} from '../ai/hybridAiService';
import { calculateBudgetImpact } from '../core/budgetMath';
import { formatMinorUnits } from '../core/money';
import type {
  BudgetSummarySync,
  OnlineAlternativesResult,
  PausedPurchaseItem,
} from '../core/types';
import {
  getCachedBudgetSummary,
  getCachedPausedItems,
  getPreferences,
  getStoredAuthProfile,
  isOriginEnabled,
  refreshBudgetSummaryFromFirestore,
  savePreferences,
  setCachedBudgetSummary,
  setOriginEnabled,
  signInWithEmail,
  signOutAccount,
} from '../sync/firebaseSync';

const FIXTURE_CHECKOUT_PAYLOAD = {
  merchantName: 'SpendPause Market',
  productTitle: 'Studio Lite Wireless Earbuds',
  currency: 'GHS',
  subtotalMinor: 9000,
  shippingMinor: 1000,
  discountMinor: 0,
  totalMinor: 10000,
  visibleSummaryText:
    'Order Summary\nStudio Lite Wireless Earbuds x1 - GH₵90.00\nStandard Delivery - GH₵10.00\nOrder Total: GH₵100.00',
};

function byId<T extends HTMLElement>(id: string): T {
  const el = document.getElementById(id);
  if (!el) throw new Error(`Missing element #${id}`);
  return el as T;
}

function escapeHtml(text: string): string {
  return text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

async function renderAuthState(): Promise<void> {
  const profile = await getStoredAuthProfile();
  const signedOut = byId('auth-signed-out');
  const signedIn = byId('auth-signed-in');

  if (profile) {
    signedOut.classList.add('hidden');
    signedIn.classList.remove('hidden');
    byId('auth-user-email').textContent = profile.email ?? profile.uid;
  } else {
    signedOut.classList.remove('hidden');
    signedIn.classList.add('hidden');
  }
}

async function renderBudgetSummary(): Promise<void> {
  const summary = await getCachedBudgetSummary();
  const container = byId('summary-content');

  if (!summary) {
    container.innerHTML =
      '<p class="muted">No budget summary paired yet. Sign in on mobile and enable summary sharing, or load the GH₵620 fixture for verification.</p>';
    return;
  }

  if (!summary.sharingEnabled) {
    container.innerHTML =
      '<p class="muted"><strong>Sharing revoked:</strong> Budget summary sharing is turned off on your phone. Cached balances have been cleared.</p>';
    return;
  }

  const trackedStr =
    summary.trackedBalanceMinor !== null
      ? `${formatMinorUnits(summary.trackedBalanceMinor, summary.currency)} tracked`
      : 'Spending-only mode';

  const billsStr =
    summary.upcomingBillsTotalMinor > 0 && summary.projectedAfterBillsMinor !== null
      ? `<div class="muted">Upcoming bills: ${escapeHtml(
          formatMinorUnits(summary.upcomingBillsTotalMinor, summary.currency)
        )} · Projected after bills: <strong>${escapeHtml(
          formatMinorUnits(summary.projectedAfterBillsMinor, summary.currency)
        )}</strong></div>`
      : '';

  const categoriesHtml = summary.categories
    .map((c) => {
      const rem = c.limitMinor - c.spentMinor;
      return `<div class="list-item">
        <strong>${escapeHtml(c.name)}</strong> (${escapeHtml(c.period)}):
        ${escapeHtml(formatMinorUnits(c.spentMinor, summary.currency))} / ${escapeHtml(
          formatMinorUnits(c.limitMinor, summary.currency)
        )}
        (${rem >= 0 ? `${escapeHtml(formatMinorUnits(rem, summary.currency))} left` : `${escapeHtml(formatMinorUnits(Math.abs(rem), summary.currency))} over`})
      </div>`;
    })
    .join('');

  container.innerHTML = `
    <div class="big-amount">${escapeHtml(trackedStr)}</div>
    ${billsStr}
    <div class="label">Revision #${summary.revision} · Updated ${escapeHtml(
      new Date(summary.updatedAt).toLocaleString()
    )}</div>
    ${categoriesHtml ? `<div style="margin-top:8px;">${categoriesHtml}</div>` : ''}
  `;
}

async function renderPausedItems(): Promise<void> {
  const items: PausedPurchaseItem[] = await getCachedPausedItems();
  const container = byId('paused-list');

  if (items.length === 0) {
    container.innerHTML = '<p class="muted">No paused items yet.</p>';
    return;
  }

  container.innerHTML = items
    .map(
      (item) => `
      <div class="list-item">
        <div class="row-between">
          <strong>${escapeHtml(item.title)}</strong>
          <span class="pill teal">${escapeHtml(item.status)}</span>
        </div>
        <div class="muted">
          ${escapeHtml(formatMinorUnits(item.amountMinor, item.currency))} at ${escapeHtml(
            item.merchant
          )} · ${escapeHtml(item.category)}
        </div>
        <div class="label">Source: ${escapeHtml(item.inferenceSource)} · Remind ${escapeHtml(
          new Date(item.remindAt).toLocaleString()
        )}</div>
      </div>`
    )
    .join('');
}

async function renderOnlineSearchResult(): Promise<void> {
  const stored = await chrome.storage.local.get('spendpause_last_search_result');
  const result = stored.spendpause_last_search_result as
    | OnlineAlternativesResult
    | undefined;
  const container = byId('search-results');
  const suggestionsHost = byId('search-suggestions-host');
  suggestionsHost.innerHTML = '';

  if (!result) return;

  if (result.errorMessage) {
    container.innerHTML = `
      <div class="muted">Online search unavailable: ${escapeHtml(result.errorMessage)}</div>
      <button id="btn-retry-search" class="btn tiny">Retry search</button>
    `;
    document
      .getElementById('btn-retry-search')
      ?.addEventListener('click', async () => {
        container.textContent = 'Retrying online search…';
        const retried = await findCheaperOptionsWithSearch({
          productTitle: result.query,
          currency: 'GHS',
          currentAmountMinor: 10000,
        });
        await chrome.storage.local.set({ spendpause_last_search_result: retried });
        await renderOnlineSearchResult();
      });
    return;
  }

  const linksHtml = result.sources
    .map(
      (s) =>
        `<a class="source-link" href="${escapeHtml(s.uri)}" target="_blank" rel="noopener noreferrer">${escapeHtml(
          s.title
        )}</a>`
    )
    .join('');

  container.innerHTML = `
    <div style="white-space:pre-wrap;margin-bottom:8px;">${escapeHtml(result.summaryText)}</div>
    ${linksHtml ? `<div class="label">Sources:</div>${linksHtml}` : ''}
  `;

  // Render required Google Search suggestions safely via srcdoc iframe (Rule #3 CSP compliance)
  if (result.searchSuggestionsHtml) {
    const iframe = document.createElement('iframe');
    iframe.className = 'suggestions-frame';
    iframe.sandbox.add('allow-popups', 'allow-popups-to-escape-sandbox');
    iframe.srcdoc = result.searchSuggestionsHtml;
    suggestionsHost.appendChild(iframe);
  }
}

async function renderStoreStatus(): Promise<{ origin: string | null; tabId?: number }> {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  const label = byId('active-store-label');
  if (!tab?.url || (!tab.url.startsWith('http://') && !tab.url.startsWith('https://'))) {
    label.textContent = 'Open a store tab (http/https) to configure automatic checkout checks.';
    return { origin: null };
  }
  const origin = new URL(tab.url).origin;
  const enabled = await isOriginEnabled(origin);
  label.textContent = `${origin} — ${enabled ? 'Enabled for automatic checks' : 'Disabled'}`;
  return { origin, tabId: tab.id };
}

async function refreshDiagnostics(): Promise<void> {
  const readiness = await getDeviceModelReadiness();
  const appCheck = await verifyAppCheckToken();

  byId('nano-status').textContent = readiness.promptApiPresent
    ? `${readiness.availability} (${readiness.readyForOffline ? 'offline ready' : 'not yet ready'})`
    : 'Prompt API unavailable';

  byId('appcheck-status').textContent = appCheck.ok
    ? `Active (${readiness.appCheckMode})`
    : `Unavailable (${appCheck.error ?? 'offline'})`;

  const pill = byId('runtime-pill');
  pill.textContent = readiness.readyForOffline ? 'Nano Ready' : 'Hybrid Mode';
}

async function runFixtureCheck(
  forceMode?: 'PREFER_ON_DEVICE' | 'ONLY_ON_DEVICE' | 'ONLY_IN_CLOUD'
): Promise<void> {
  const box = byId('fixture-result');
  box.classList.remove('hidden');
  box.textContent = 'Running Firebase AI Logic check on GH₵100 fixture…';

  const prefs = await getPreferences();
  const parsed = await analyzeCheckoutWithFirebaseAI({
    rawPayload: FIXTURE_CHECKOUT_PAYLOAD,
    allowCloudFallback: prefs.cloudFallbackOptIn,
    forceMode,
  });

  let summary = await getCachedBudgetSummary();
  if (!summary) {
    summary = {
      ownerUid: 'fixture-preview',
      sharingEnabled: true,
      revision: 1,
      currency: 'GHS',
      trackedBalanceMinor: 62000,
      upcomingBillsTotalMinor: 0,
      projectedAfterBillsMinor: 62000,
      categories: [
        {
          id: 'shopping',
          name: 'Shopping',
          period: 'monthly',
          spentMinor: 22000,
          limitMinor: 25000,
        },
      ],
      updatedAt: new Date().toISOString(),
    };
  }

  const impact =
    parsed.amountMinor !== null
      ? calculateBudgetImpact({
          summary,
          purchaseAmountMinor: parsed.amountMinor,
          purchaseCurrency: parsed.currency,
          suggestedCategory: parsed.suggestedCategory,
        })
      : null;

  box.innerHTML = `
    <div><strong>Product:</strong> ${escapeHtml(parsed.productTitle)}</div>
    <div><strong>Parsed Amount:</strong> ${
      parsed.amountMinor !== null
        ? escapeHtml(formatMinorUnits(parsed.amountMinor, parsed.currency))
        : 'Uncertain (manual entry needed)'
    } (${escapeHtml(parsed.currency)})</div>
    <div><strong>Category:</strong> ${escapeHtml(parsed.suggestedCategory)}</div>
    <div><strong>Inference Source:</strong> <strong>${escapeHtml(parsed.sourceLabel)}</strong> (<code>${escapeHtml(
      parsed.inferenceSource
    )}</code>${parsed.modelName ? ` · ${escapeHtml(parsed.modelName)}` : ''})</div>
    ${
      impact?.projectedAfterPurchaseMinor !== null && impact?.projectedAfterPurchaseMinor !== undefined
        ? `<div><strong>Budget Impact:</strong> ${escapeHtml(
            formatMinorUnits(impact.projectedAfterPurchaseMinor, impact.currency)
          )} after purchase</div>`
        : ''
    }
    ${
      parsed.errorMessage
        ? `<div style="color:#b91c1c;margin-top:4px;"><strong>Note:</strong> ${escapeHtml(
            parsed.errorMessage
          )}</div>`
        : ''
    }
  `;
}

async function init(): Promise<void> {
  const prefs = await getPreferences();
  const cloudToggle = byId<HTMLInputElement>('toggle-cloud-fallback');
  cloudToggle.checked = prefs.cloudFallbackOptIn;

  cloudToggle.addEventListener('change', async () => {
    await savePreferences({ cloudFallbackOptIn: cloudToggle.checked });
  });

  byId('btn-signin').addEventListener('click', async () => {
    const email = byId<HTMLInputElement>('auth-email').value.trim();
    const password = byId<HTMLInputElement>('auth-password').value;
    const status = byId('auth-status');
    status.textContent = 'Signing in…';
    try {
      await signInWithEmail(email, password, false);
      status.textContent = 'Signed in and synced.';
      await renderAuthState();
      await renderBudgetSummary();
      await renderPausedItems();
    } catch (err) {
      status.textContent = err instanceof Error ? err.message : String(err);
    }
  });

  byId('btn-signup').addEventListener('click', async () => {
    const email = byId<HTMLInputElement>('auth-email').value.trim();
    const password = byId<HTMLInputElement>('auth-password').value;
    const status = byId('auth-status');
    status.textContent = 'Creating account…';
    try {
      await signInWithEmail(email, password, true);
      status.textContent = 'Account created and signed in.';
      await renderAuthState();
      await renderBudgetSummary();
    } catch (err) {
      status.textContent = err instanceof Error ? err.message : String(err);
    }
  });

  byId('btn-signout').addEventListener('click', async () => {
    await signOutAccount();
    byId('auth-status').textContent = 'Signed out. Cached budget cleared.';
    await renderAuthState();
    await renderBudgetSummary();
    await renderPausedItems();
  });

  byId('btn-sync-now').addEventListener('click', async () => {
    byId('auth-status').textContent = 'Syncing…';
    try {
      await refreshBudgetSummaryFromFirestore();
      byId('auth-status').textContent = 'Sync complete.';
      await renderBudgetSummary();
      await renderPausedItems();
    } catch (err) {
      byId('auth-status').textContent = err instanceof Error ? err.message : String(err);
    }
  });

  byId('btn-load-demo-snapshot').addEventListener('click', async () => {
    const demoSummary: BudgetSummarySync = {
      ownerUid: 'demo-local-fixture',
      sharingEnabled: true,
      revision: 1,
      currency: 'GHS',
      trackedBalanceMinor: 62000,
      upcomingBillsTotalMinor: 0,
      projectedAfterBillsMinor: 62000,
      categories: [
        {
          id: 'shopping',
          name: 'Shopping',
          period: 'monthly',
          spentMinor: 22000,
          limitMinor: 25000,
        },
      ],
      updatedAt: new Date().toISOString(),
    };
    await setCachedBudgetSummary(demoSummary);
    await renderBudgetSummary();
  });

  byId('btn-enable-store').addEventListener('click', async () => {
    const { origin, tabId } = await renderStoreStatus();
    if (!origin) return;
    await chrome.runtime.sendMessage({
      type: 'REQUEST_STORE_PERMISSION',
      origin,
      tabId,
    });
    await renderStoreStatus();
  });

  byId('btn-disable-store').addEventListener('click', async () => {
    const { origin } = await renderStoreStatus();
    if (!origin) return;
    await setOriginEnabled(origin, false);
    await renderStoreStatus();
  });

  byId('btn-prepare-nano').addEventListener('click', async () => {
    const nanoLabel = byId('nano-status');
    nanoLabel.textContent = 'Preparing on-device model…';
    try {
      const res = await prepareOnDeviceModel((pct) => {
        nanoLabel.textContent = `Downloading Gemini Nano: ${pct}%`;
      });
      nanoLabel.textContent = `Ready (${res.status})`;
      await refreshDiagnostics();
    } catch (err) {
      nanoLabel.textContent = `Error: ${err instanceof Error ? err.message : String(err)}`;
    }
  });

  byId('btn-run-fixture').addEventListener('click', () => runFixtureCheck('PREFER_ON_DEVICE'));
  byId('btn-run-local-only').addEventListener('click', () => runFixtureCheck('ONLY_ON_DEVICE'));
  byId('btn-run-cloud-only').addEventListener('click', () => runFixtureCheck('ONLY_IN_CLOUD'));

  chrome.storage.onChanged.addListener(async (changes) => {
    if (changes.spendpause_last_search_result) {
      await renderOnlineSearchResult();
    }
    if (changes.spendpause_paused_items) {
      await renderPausedItems();
    }
    if (changes.spendpause_budget_summary) {
      await renderBudgetSummary();
    }
  });

  await Promise.all([
    renderAuthState(),
    renderBudgetSummary(),
    renderPausedItems(),
    renderOnlineSearchResult(),
    renderStoreStatus(),
    refreshDiagnostics(),
  ]);
}

void init();
