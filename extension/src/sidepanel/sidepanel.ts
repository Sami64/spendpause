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
  BudgetImpactProjection,
  BudgetSummarySync,
  OnlineAlternativesResult,
  ParsedPurchaseCheck,
  PausedPurchaseItem,
} from '../core/types';
import {
  getCachedBudgetSummary,
  getCachedPausedItems,
  getPreferences,
  getStoredAuthProfile,
  isOriginEnabled,
  refreshBudgetSummaryFromFirestore,
  savePausedPurchaseItem,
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

interface LiveCheckoutSnapshot {
  tabId: number;
  url: string;
  checkedAt: string;
  parsed: ParsedPurchaseCheck;
  impact: BudgetImpactProjection | null;
}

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

async function getActiveTab(): Promise<chrome.tabs.Tab | null> {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  return tab ?? null;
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
      '<p class="muted">No budget summary paired yet. Open SpendPause mobile → Pairing (top-right) → enable sharing, or click <strong>Load GH₵620 demo</strong>.</p>';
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

async function renderLiveCheckoutCard(): Promise<void> {
  const tab = await getActiveTab();
  const label = byId('active-store-label');
  const enableBtn = byId('btn-enable-store');
  const checkNowBtn = byId('btn-check-now');
  const disableBtn = byId('btn-disable-store');
  const body = byId('live-checkout-body');
  const sourcePill = byId('live-source-pill');

  if (!tab?.url || (!tab.url.startsWith('http://') && !tab.url.startsWith('https://'))) {
    label.textContent = 'Open a store checkout tab (e.g. Amazon, Microsoft, or Sample Store) to see live budget checks here.';
    enableBtn.classList.add('hidden');
    checkNowBtn.classList.add('hidden');
    disableBtn.classList.add('hidden');
    body.classList.add('hidden');
    sourcePill.classList.add('hidden');
    return;
  }

  const origin = new URL(tab.url).origin;
  const enabled = await isOriginEnabled(origin);
  const isLocal = origin.startsWith('http://localhost') || origin.startsWith('http://127.0.0.1');
  const hasPerm = isLocal
    ? true
    : await chrome.permissions.contains({ origins: [`${origin}/*`] });

  if (!enabled || !hasPerm) {
    label.textContent = `${origin} — Click below to grant store access and check this checkout live (no page reload needed).`;
    enableBtn.classList.remove('hidden');
    checkNowBtn.classList.add('hidden');
    disableBtn.classList.add('hidden');
    body.classList.add('hidden');
    sourcePill.classList.add('hidden');
    return;
  }

  label.textContent = `${origin} — Active (live checkout detection)`;
  enableBtn.classList.add('hidden');
  checkNowBtn.classList.remove('hidden');
  disableBtn.classList.remove('hidden');

  const stored = await chrome.storage.local.get('spendpause_live_checkout');
  const live = stored.spendpause_live_checkout as LiveCheckoutSnapshot | undefined;

  if (!live || live.tabId !== tab.id) {
    sourcePill.classList.add('hidden');
    body.classList.remove('hidden');
    body.innerHTML =
      '<div class="muted" style="margin:0;">No checkout order total detected on this tab yet. Navigate to checkout or click <strong>Re-check page</strong>.</div>';
    return;
  }

  // Recompute impact live against latest synced budget summary!
  const summary = await getCachedBudgetSummary();
  const parsed = live.parsed;
  const impact =
    parsed.amountMinor !== null
      ? calculateBudgetImpact({
          summary,
          purchaseAmountMinor: parsed.amountMinor,
          purchaseCurrency: parsed.currency,
          suggestedCategory: parsed.suggestedCategory,
        })
      : null;

  sourcePill.classList.remove('hidden');
  sourcePill.textContent = parsed.sourceLabel;
  sourcePill.className =
    parsed.inferenceSource === 'IN_CLOUD'
      ? 'pill blue'
      : parsed.inferenceSource === 'MANUAL'
        ? 'pill amber'
        : 'pill teal';

  let headline = '';
  if (parsed.amountMinor === null) {
    headline = '<div class="big-amount">Total uncertain</div>';
  } else if (impact?.hasBudgetSummary && impact.projectedAfterPurchaseMinor !== null) {
    const colorStyle = impact.projectedAfterPurchaseMinor < 0 ? 'color:#b91c1c;' : 'color:#0f766e;';
    headline = `<div class="big-amount" style="${colorStyle}">${escapeHtml(
      formatMinorUnits(impact.projectedAfterPurchaseMinor, impact.currency)
    )} after purchase</div>`;
  } else {
    headline = `<div class="big-amount">${escapeHtml(
      formatMinorUnits(parsed.amountMinor, parsed.currency)
    )}</div>`;
  }

  const categoryNote = impact?.matchedCategory
    ? impact.matchedCategory.overLimitByMinor > 0
      ? `<div style="color:#b91c1c;font-weight:600;margin:4px 0;">${escapeHtml(
          impact.matchedCategory.name
        )}: ${escapeHtml(
          formatMinorUnits(impact.matchedCategory.overLimitByMinor, impact.currency)
        )} over your ${escapeHtml(
          formatMinorUnits(impact.matchedCategory.limitMinor, impact.currency)
        )} limit</div>`
      : `<div class="muted">${escapeHtml(impact.matchedCategory.name)} limit: ${escapeHtml(
          formatMinorUnits(impact.matchedCategory.remainingAfterMinor, impact.currency)
        )} remaining</div>`
    : '';

  const note = impact?.staleReason
    ? `<div style="color:#92400e;margin:4px 0;">${escapeHtml(impact.staleReason)}</div>`
    : '';

  body.classList.remove('hidden');
  body.innerHTML = `
    <div><strong>${escapeHtml(parsed.productTitle)}</strong> · ${escapeHtml(parsed.merchantName)}</div>
    <div class="label">${
      parsed.amountMinor !== null
        ? escapeHtml(formatMinorUnits(parsed.amountMinor, parsed.currency))
        : 'Manual total'
    } · ${escapeHtml(parsed.suggestedCategory)} · ${escapeHtml(parsed.inferenceSource)}${
      parsed.modelName ? ` (${escapeHtml(parsed.modelName)})` : ''
    }</div>
    ${headline}
    ${categoryNote}
    ${note}
    <div class="btn-row" style="margin-top:8px;">
      <button id="btn-live-pause" class="btn primary">Wait 24 hours</button>
      <button id="btn-live-cheaper" class="btn secondary">Find a cheaper option</button>
    </div>
    <div id="live-action-feedback" class="status-text"></div>
  `;

  document.getElementById('btn-live-pause')?.addEventListener('click', async () => {
    const now = new Date();
    const remindAt = new Date(now.getTime() + 24 * 60 * 60 * 1000);
    const saved = await savePausedPurchaseItem({
      id: `pause_${crypto.randomUUID()}`,
      title: parsed.productTitle,
      merchant: parsed.merchantName,
      amountMinor: parsed.amountMinor ?? 0,
      currency: parsed.currency,
      category: parsed.suggestedCategory,
      status: 'waiting',
      sourceClient: 'chrome',
      inferenceSource: parsed.inferenceSource,
      modelName: parsed.modelName,
      productUrl: live.url || null,
      createdAt: now.toISOString(),
      remindAt: remindAt.toISOString(),
      updatedAt: now.toISOString(),
    });
    const fb = document.getElementById('live-action-feedback');
    if (fb) {
      fb.textContent = saved.synced
        ? 'Paused for 24h & synced to your phone. Balance unchanged.'
        : 'Paused locally for 24h (will sync once signed in). Balance unchanged.';
    }
    await renderPausedItems();
  });

  document.getElementById('btn-live-cheaper')?.addEventListener('click', async () => {
    const fb = document.getElementById('live-action-feedback');
    if (fb) fb.textContent = 'Searching online alternatives…';
    const searchResult = await findCheaperOptionsWithSearch({
      productTitle: parsed.productTitle,
      currency: parsed.currency,
      currentAmountMinor: parsed.amountMinor ?? 0,
    });
    await chrome.storage.local.set({ spendpause_last_search_result: searchResult });
    if (fb) fb.textContent = 'Updated Online Alternatives below.';
    await renderOnlineSearchResult();
  });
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
    const cleanError = result.errorMessage.includes('[429')
      ? 'Google Search grounding quota is unavailable on the Spark free tier. Tap Retry after enabling Blaze billing.'
      : result.errorMessage;
    container.innerHTML = `
      <div class="muted">${escapeHtml(cleanError)}</div>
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

  if (result.searchSuggestionsHtml) {
    const iframe = document.createElement('iframe');
    iframe.className = 'suggestions-frame';
    iframe.sandbox.add('allow-popups', 'allow-popups-to-escape-sandbox');
    iframe.srcdoc = result.searchSuggestionsHtml;
    suggestionsHost.appendChild(iframe);
  }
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

async function triggerActiveTabCheck(): Promise<void> {
  const tab = await getActiveTab();
  if (!tab?.id || !tab.url) return;
  await chrome.runtime.sendMessage({
    type: 'INJECT_ACTIVE_TAB',
    tabId: tab.id,
    url: tab.url,
  });
}

async function init(): Promise<void> {
  const prefs = await getPreferences();
  const cloudToggle = byId<HTMLInputElement>('toggle-cloud-fallback');
  cloudToggle.checked = prefs.cloudFallbackOptIn;

  cloudToggle.addEventListener('change', async () => {
    await savePreferences({ cloudFallbackOptIn: cloudToggle.checked });
  });

  // 1-click store enablement DIRECTLY in sidepanel user gesture -> instant check, ZERO page reload!
  byId('btn-enable-store').addEventListener('click', async () => {
    const tab = await getActiveTab();
    if (!tab?.id || !tab.url) return;
    const origin = new URL(tab.url).origin;
    const isLocal = origin.startsWith('http://localhost') || origin.startsWith('http://127.0.0.1');

    let granted = true;
    if (!isLocal) {
      granted = await chrome.permissions.request({ origins: [`${origin}/*`] });
    }
    if (!granted) return;

    await setOriginEnabled(origin, true);
    await triggerActiveTabCheck();
    await renderLiveCheckoutCard();
  });

  byId('btn-check-now').addEventListener('click', async () => {
    await triggerActiveTabCheck();
    await renderLiveCheckoutCard();
  });

  byId('btn-disable-store').addEventListener('click', async () => {
    const tab = await getActiveTab();
    if (!tab?.url) return;
    const origin = new URL(tab.url).origin;
    await setOriginEnabled(origin, false);
    await renderLiveCheckoutCard();
  });

  byId('btn-signin').addEventListener('click', async () => {
    const email = byId<HTMLInputElement>('auth-email').value.trim();
    const password = byId<HTMLInputElement>('auth-password').value;
    const status = byId('auth-status');
    status.textContent = 'Signing in…';
    try {
      await signInWithEmail(email, password, false);
      status.textContent = 'Signed in and synced.';
      await Promise.all([
        renderAuthState(),
        renderBudgetSummary(),
        renderPausedItems(),
        renderLiveCheckoutCard(),
      ]);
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
      await Promise.all([
        renderAuthState(),
        renderBudgetSummary(),
        renderLiveCheckoutCard(),
      ]);
    } catch (err) {
      status.textContent = err instanceof Error ? err.message : String(err);
    }
  });

  byId('btn-signout').addEventListener('click', async () => {
    await signOutAccount();
    byId('auth-status').textContent = 'Signed out. Cached budget cleared.';
    await Promise.all([
      renderAuthState(),
      renderBudgetSummary(),
      renderPausedItems(),
      renderLiveCheckoutCard(),
    ]);
  });

  byId('btn-sync-now').addEventListener('click', async () => {
    byId('auth-status').textContent = 'Syncing…';
    try {
      await refreshBudgetSummaryFromFirestore();
      byId('auth-status').textContent = 'Sync complete.';
      await Promise.all([
        renderBudgetSummary(),
        renderPausedItems(),
        renderLiveCheckoutCard(),
      ]);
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
    await Promise.all([renderBudgetSummary(), renderLiveCheckoutCard()]);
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

  // Automatically stay live as user switches tabs or navigates between checkouts!
  chrome.tabs.onActivated.addListener(async () => {
    await triggerActiveTabCheck();
    await renderLiveCheckoutCard();
  });

  chrome.tabs.onUpdated.addListener(async (_tabId, changeInfo) => {
    if (changeInfo.status === 'complete' || changeInfo.url) {
      await renderLiveCheckoutCard();
    }
  });

  chrome.storage.onChanged.addListener(async (changes) => {
    if (changes.spendpause_live_checkout) {
      await renderLiveCheckoutCard();
    }
    if (changes.spendpause_last_search_result) {
      await renderOnlineSearchResult();
    }
    if (changes.spendpause_paused_items) {
      await renderPausedItems();
    }
    if (changes.spendpause_budget_summary) {
      await Promise.all([renderBudgetSummary(), renderLiveCheckoutCard()]);
    }
  });

  await Promise.all([
    renderAuthState(),
    renderBudgetSummary(),
    renderPausedItems(),
    renderOnlineSearchResult(),
    refreshDiagnostics(),
  ]);
  await triggerActiveTabCheck();
  await renderLiveCheckoutCard();
}

void init();
