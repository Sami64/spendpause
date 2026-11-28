import {
  analyzeCheckoutWithFirebaseAI,
  findCheaperOptionsWithSearch,
  getDeviceModelReadiness,
  prepareOnDeviceModel,
  verifyAppCheckToken,
} from '../ai/hybridAiService';
import { calculateBudgetImpact } from '../core/budgetMath';
import { ONBOARDING_COMPLETE_KEY } from '../core/onboarding';
import { formatMinorUnits, parseCurrencyAmountToMinor } from '../core/money';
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

declare const __SPENDPAUSE_IS_DEV__: boolean;

const APPEARANCE_KEY = 'spendpause_appearance';
type Appearance = 'system' | 'light' | 'dark';
const setupSteps = ['welcome', 'account', 'theme', 'ai'] as const;
type SetupStep = typeof setupSteps[number];
let setupStep: SetupStep | null = null;
let savingSetup = false;

let checkoutRefresh = 0;
let renderedCheckout = '';
let allowStoreOrigin: string | null = null;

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

function setPasswordVisible(visible: boolean): void {
  byId<HTMLInputElement>('auth-password').type = visible ? 'text' : 'password';
  const toggle = byId('btn-toggle-password');
  const label = visible ? 'Hide password' : 'Show password';
  toggle.setAttribute('aria-label', label);
  toggle.title = label;
  toggle.toggleAttribute('data-visible', visible);
}

function setView(view: 'overview' | 'settings', pairing = false): void {
  setPasswordVisible(false);
  const settings = view === 'settings';
  byId('overview-view').hidden = settings;
  byId('settings-view').hidden = !settings;
  byId('btn-settings').hidden = settings;
  byId('btn-overview').hidden = !settings;
  window.scrollTo(0, 0);
  if (pairing) {
    const account = byId<HTMLDetailsElement>('auth-section');
    account.open = true;
    account.querySelector('summary')?.focus();
  } else {
    byId(`${view}-title`).focus({ preventScroll: true });
  }
}

function showSetupStep(step: SetupStep): void {
  setPasswordVisible(false);
  setupStep = step;
  const setup = byId('setup-view');
  setup.hidden = false;
  const index = setupSteps.indexOf(step);
  for (const name of setupSteps) byId(`setup-${name}`).hidden = name !== step;
  byId('btn-setup-back').hidden = index === 0;
  const progress = byId('setup-progress');
  progress.setAttribute('aria-label', `Step ${index + 1} of ${setupSteps.length}`);
  Array.from(progress.children).forEach((dot, position) => {
    dot.toggleAttribute('data-current', position === index);
    dot.toggleAttribute('data-complete', position < index);
  });
  byId('setup-status').textContent = '';
  window.scrollTo(0, 0);
  byId(`setup-${step}`).querySelector('h1')?.focus({ preventScroll: true });
  if (step === 'ai') void refreshModelStatus();
}

function openSetup(): void {
  byId('overview-view').hidden = true;
  byId('settings-view').hidden = true;
  byId('btn-settings').hidden = true;
  byId('btn-overview').hidden = true;
  byId('setup-pairing-slot').append(byId('pairing-controls'));
  byId('setup-appearance-slot').append(byId('appearance-controls'));
  byId('setup-model-slot').append(byId('model-controls'));
  showSetupStep('welcome');
}

function leaveSetup(): void {
  if (!setupStep) return;
  setupStep = null;
  byId('setup-view').hidden = true;
  byId('auth-section').append(byId('pairing-controls'));
  byId('appearance-section').append(byId('appearance-controls'));
  byId('ai-settings-content').prepend(byId('model-controls'));
  setView('overview');
}

async function finishSetup(): Promise<void> {
  if (savingSetup) return;
  savingSetup = true;
  try {
    await chrome.storage.local.set({ [ONBOARDING_COMPLETE_KEY]: true });
    leaveSetup();
  } catch {
    byId('setup-status').textContent = 'Couldn’t save setup. Try again.';
  } finally {
    savingSetup = false;
  }
}

function applyAppearance(value: unknown): void {
  const appearance: Appearance = value === 'light' || value === 'dark' ? value : 'system';
  document.documentElement.dataset.appearance = appearance;
  const radio = document.querySelector<HTMLInputElement>(`input[name="appearance"][value="${appearance}"]`);
  if (radio) radio.checked = true;
  byId('appearance-value').textContent = appearance[0].toUpperCase() + appearance.slice(1);
}

async function renderAuthState(): Promise<void> {
  const profile = await getStoredAuthProfile();
  byId('auth-signed-out').hidden = Boolean(profile);
  byId('auth-signed-in').hidden = !profile;
  byId('auth-user-email').textContent = profile?.email ?? profile?.uid ?? '';
  byId('pair-state').textContent = profile ? 'Signed in' : 'Sign in';
  const next = byId('btn-setup-account-next');
  next.textContent = profile ? 'Continue' : 'Continue without an account';
  next.classList.toggle('primary', Boolean(profile));
  next.classList.toggle('ghost', !profile);
}

async function renderBudgetSummary(): Promise<void> {
  const [summary, profile] = await Promise.all([getCachedBudgetSummary(), getStoredAuthProfile()]);
  const container = byId('summary-content');
  const limitsSection = byId('limits-section');
  const isDemo = summary?.ownerUid === 'demo-local-fixture';
  if (!summary?.sharingEnabled) {
    limitsSection.hidden = true;
    const title = summary ? 'Sharing is off' : 'Bring your budget here';
    const note = profile
      ? 'Turn on Share with Chrome in SpendPause on your phone.'
      : 'Pair your phone to see what you’ll have left after a purchase.';
    container.innerHTML = `
      <p class="balance-label">Your budget</p>
      <h2>${title}</h2>
      <p class="muted">${note}</p>
      <button id="btn-pair-phone" type="button" class="btn">${profile ? 'Pairing settings' : 'Pair your phone'}</button>
    `;
    byId('btn-pair-phone').addEventListener('click', () => setView('settings', true));
    return;
  }

  const amount = summary.trackedBalanceMinor === null
    ? null
    : formatMinorUnits(summary.trackedBalanceMinor, summary.currency).replace('GH₵', 'GH₵\u00a0');
  const afterBills = summary.upcomingBillsTotalMinor > 0 && summary.projectedAfterBillsMinor !== null
    ? formatMinorUnits(summary.projectedAfterBillsMinor, summary.currency)
    : null;
  const updated = new Date(summary.updatedAt);
  const updateText = Number.isFinite(updated.getTime())
    ? `Updated ${updated.toLocaleDateString(undefined, { month: 'short', day: 'numeric' })} at ${updated.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' })}`
    : 'Last update unknown';

  container.innerHTML = `
    <p class="balance-label">${isDemo ? 'Demo budget' : 'Tracked balance'}</p>
    ${amount === null ? '<h2>Spending only</h2>' : `<p class="big-amount">${escapeHtml(amount)}</p>`}
    <p class="muted">${escapeHtml(updateText)}</p>
    ${afterBills ? `<p class="balance-note muted"><strong>${escapeHtml(afterBills)}</strong> after bills</p>` : ''}
    ${isDemo ? '<button id="btn-clear-demo" type="button" class="btn">Clear demo budget</button>' : ''}
  `;
  document.getElementById('btn-clear-demo')?.addEventListener('click', async () => {
    await setCachedBudgetSummary(null);
    await Promise.all([renderBudgetSummary(), renderLiveCheckoutCard()]);
  });
  limitsSection.hidden = summary.categories.length === 0;
  byId('limits-list').innerHTML = summary.categories.map((category) => {
    const left = category.limitMinor - category.spentMinor;
    const amount = formatMinorUnits(Math.abs(left), summary.currency);
    const spent = formatMinorUnits(category.spentMinor, summary.currency);
    const limit = formatMinorUnits(category.limitMinor, summary.currency);
    return `<div class="list-item">
      <div class="row-between"><strong>${escapeHtml(category.name)}</strong>
        <span class="${left < 0 ? 'danger' : 'muted'}">${escapeHtml(amount)} ${left < 0 ? 'over' : 'left'}</span>
      </div>
      <p class="muted">${escapeHtml(spent)} of ${escapeHtml(limit)} · ${escapeHtml(category.period)}</p>
    </div>`;
  }).join('');
}

async function renderLiveCheckoutCard(): Promise<void> {
  const refresh = ++checkoutRefresh;
  const tab = await getActiveTab();
  if (refresh !== checkoutRefresh) return;
  const label = byId('active-store-label');
  const body = byId('live-checkout-body');
  const source = byId('live-source-pill');
  const enable = byId<HTMLButtonElement>('btn-enable-store');
  const storeControls = byId<HTMLDetailsElement>('store-controls-row');
  const page = tab?.url ? new URL(tab.url) : null;
  const local = page?.protocol === 'http:' && ['localhost', '127.0.0.1'].includes(page.hostname);
  const supported = page?.protocol === 'https:' || local;
  const origin = supported ? page?.origin ?? null : null;

  if (!origin) {
    allowStoreOrigin = null;
    label.textContent = 'Open a store’s checkout to check the total here.';
    enable.classList.add('hidden');
    storeControls.classList.add('hidden');
    body.classList.add('hidden');
    source.classList.add('hidden');
    return;
  }

  const [enabled, hasPermission, stored, summary] = await Promise.all([
    isOriginEnabled(origin),
    local ? true : chrome.permissions.contains({ origins: [`${origin}/*`] }),
    chrome.storage.local.get('spendpause_live_checkout'),
    getCachedBudgetSummary(),
  ]);
  if (refresh !== checkoutRefresh) return;
  const allowed = enabled && hasPermission;
  allowStoreOrigin = allowed ? null : origin;
  enable.classList.toggle('hidden', allowed);
  storeControls.classList.toggle('hidden', !allowed);
  byId('btn-check-now').classList.toggle('hidden', !allowed);
  byId('btn-disable-store').classList.toggle('hidden', !allowed);
  const live = stored.spendpause_live_checkout as LiveCheckoutSnapshot | undefined;
  const hasResult = allowed && live?.tabId === tab?.id && live?.url === tab?.url;

  label.textContent = allowed
    ? (hasResult ? page!.hostname : `${page!.hostname} · Looking for a checkout total`)
    : `Allow SpendPause to check totals on ${page!.hostname}.`;
  body.classList.toggle('hidden', !hasResult);
  source.classList.toggle('hidden', !hasResult);
  if (!hasResult || !live) return;

  const parsed = live.parsed;
  const impact = parsed.amountMinor === null ? null : calculateBudgetImpact({
    summary, purchaseAmountMinor: parsed.amountMinor,
    purchaseCurrency: parsed.currency, suggestedCategory: parsed.suggestedCategory,
  });
  source.textContent = parsed.sourceLabel;
  const signature = JSON.stringify([tab?.id, live.url, parsed, summary]);
  if (renderedCheckout === signature) return;
  renderedCheckout = signature;

  const needsTotal = parsed.needsManualTotal || parsed.amountMinor === null;
  const total = parsed.amountMinor === null ? '' : formatMinorUnits(parsed.amountMinor, parsed.currency);
  const projected = impact?.projectedAfterPurchaseMinor;
  const hasProjection = !needsTotal && projected != null;
  const metric = hasProjection ? formatMinorUnits(projected, impact!.currency) : total;
  const category = impact?.matchedCategory;
  const note = impact?.hasBudgetSummary ? impact.staleReason : null;

  body.innerHTML = `
    <p><strong>${escapeHtml(parsed.productTitle)}</strong></p>
    ${needsTotal ? `
      <form id="live-total-form" class="field-group" aria-label="Enter checkout total">
        <label for="live-total">Checkout total</label>
        <input id="live-total" name="total" inputmode="decimal" type="text" required />
        <button type="submit" class="btn primary">Check total</button>
      </form>` : `
      <div>
        <p class="metric-label">${hasProjection ? 'After purchase' : 'Checkout total'}</p>
        <p class="big-amount checkout-amount${hasProjection && projected < 0 ? ' danger' : ''}">${escapeHtml(metric)}</p>
        ${hasProjection ? `<p class="muted">Order total ${escapeHtml(total)}</p>` : ''}
      </div>`}
    ${!needsTotal && category ? `<p class="${category.overLimitByMinor > 0 ? 'inline-note danger' : 'muted'}">
      ${escapeHtml(formatMinorUnits(Math.abs(category.remainingAfterMinor), impact!.currency))}
      ${category.overLimitByMinor > 0 ? 'over' : 'left in'} your ${escapeHtml(category.name)} limit
    </p>` : ''}
    ${note ? `<p class="inline-note">${escapeHtml(note)}</p>` : ''}
    ${needsTotal ? '' : `<div class="btn-row">
      <button id="btn-live-pause" type="button" class="btn primary">Wait 24 hours</button>
      <button id="btn-live-cheaper" type="button" class="btn secondary">Look for a lower price</button>
    </div>`}
    <p id="live-action-feedback" class="status-text" role="status"></p>
  `;

  document.getElementById('live-total-form')?.addEventListener('submit', async (event) => {
    event.preventDefault();
    const input = byId<HTMLInputElement>('live-total');
    const value = parseCurrencyAmountToMinor(input.value, parsed.currency);
    if (!value || value.amountMinor <= 0) {
      byId('live-action-feedback').textContent = 'Enter a checkout total greater than zero.';
      input.setAttribute('aria-invalid', 'true');
      input.focus();
      return;
    }
    const active = await getActiveTab();
    const current = (await chrome.storage.local.get('spendpause_live_checkout')).spendpause_live_checkout as LiveCheckoutSnapshot | undefined;
    if (active?.id !== live.tabId || active.url !== live.url || current?.checkedAt !== live.checkedAt) return;
    await chrome.storage.local.set({
      spendpause_live_checkout: {
        ...live, checkedAt: new Date().toISOString(),
        parsed: { ...parsed, ...value, needsManualTotal: false, inferenceSource: 'MANUAL', sourceLabel: 'Entered manually', modelName: null },
      },
    });
  });

  const feedback = byId('live-action-feedback');
  const pause = document.querySelector<HTMLButtonElement>('#btn-live-pause');
  pause?.addEventListener('click', async () => {
    pause.disabled = true;
    try {
      const now = new Date();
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
        remindAt: new Date(now.getTime() + 24 * 60 * 60 * 1000).toISOString(),
        updatedAt: now.toISOString(),
      });
      pause.textContent = 'Paused';
      feedback.textContent = saved.synced ? 'Saved to your phone for 24 hours.' : 'Saved here for 24 hours.';
      await renderPausedItems();
    } catch {
      feedback.textContent = 'Couldn’t pause this purchase. Try again.';
      pause.disabled = false;
    }
  });

  const search = document.querySelector<HTMLButtonElement>('#btn-live-cheaper');
  search?.addEventListener('click', async () => {
    search.disabled = true;
    feedback.textContent = 'Looking for lower prices…';
    try {
      await searchForPrices(parsed.productTitle, parsed.currency, parsed.amountMinor ?? 0);
      feedback.textContent = 'Search results are below.';
    } catch {
      feedback.textContent = 'Couldn’t search for prices. Try again.';
    } finally {
      search.disabled = false;
    }
  });
}

async function renderPausedItems(): Promise<void> {
  const items: PausedPurchaseItem[] = await getCachedPausedItems();
  byId('paused-count').textContent = items.length ? String(items.length) : '';
  byId('paused-list').innerHTML = items.length
    ? items.map((item) => {
        const status = item.status === 'waiting' ? 'On hold'
          : item.status === 'bought' ? 'Bought' : 'Dismissed';
        const reminder = new Date(item.remindAt).toLocaleString(undefined, {
          month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit',
        });
        return `<div class="list-item">
          <div class="row-between">
            <strong>${escapeHtml(item.title)}</strong>
            <span class="pill secondary">${status}</span>
          </div>
          <p class="muted">${escapeHtml(formatMinorUnits(item.amountMinor, item.currency))} · ${escapeHtml(item.merchant)}</p>
          ${item.status === 'waiting' ? `<p class="label">Review ${escapeHtml(reminder)}</p>` : ''}
        </div>`;
      }).join('')
    : 'Nothing on hold.';
}

async function searchForPrices(productTitle: string, currency: string, amountMinor: number): Promise<void> {
  const section = byId('search-section');
  section.hidden = false;
  byId('search-suggestions-host').replaceChildren();
  byId('search-results').textContent = 'Looking for lower prices…';
  section.scrollIntoView({ block: 'nearest' });
  try {
    const result = await findCheaperOptionsWithSearch({ productTitle, currency, currentAmountMinor: amountMinor });
    await chrome.storage.local.set({ spendpause_last_search_result: result });
  } finally {
    await renderOnlineSearchResult();
  }
}

async function renderOnlineSearchResult(): Promise<void> {
  const stored = await chrome.storage.local.get('spendpause_last_search_result');
  const result = stored.spendpause_last_search_result as OnlineAlternativesResult | undefined;
  const section = byId('search-section');
  const container = byId('search-results');
  const suggestionsHost = byId('search-suggestions-host');
  section.hidden = !result;
  suggestionsHost.replaceChildren();
  if (!result) {
    container.replaceChildren();
    return;
  }

  if (result.errorMessage) {
    const message = document.createElement('p');
    message.textContent = 'Online search is unavailable right now.';
    container.replaceChildren(message);
    const request = result.query.match(/^Cheaper alternatives or lower prices for "([^"]+)" compared to ([A-Z]{3}) (\d+(?:\.\d+)?)$/);
    if (request) {
      const retry = document.createElement('button');
      retry.type = 'button';
      retry.className = 'btn secondary';
      retry.textContent = 'Retry search';
      retry.addEventListener('click', () => {
        void searchForPrices(request[1], request[2], Math.round(Number(request[3]) * 100));
      });
      container.append(retry);
    }
    return;
  }

  const summary = document.createElement('p');
  summary.className = 'search-copy';
  summary.textContent = result.summaryText;
  container.replaceChildren(summary);
  const sources = document.createElement('ul');
  sources.className = 'sources';
  for (const source of result.sources) {
    const url = URL.parse(source.uri);
    if (!url || !['https:', 'http:'].includes(url.protocol)) continue;
    const link = document.createElement('a');
    link.className = 'source-link';
    link.href = url.href;
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    link.textContent = source.title;
    const item = document.createElement('li');
    item.append(link);
    sources.append(item);
  }
  if (sources.childElementCount) container.append(sources);

  if (result.searchSuggestionsHtml) {
    const iframe = document.createElement('iframe');
    iframe.title = 'Google Search suggestions';
    iframe.className = 'suggestions-frame';
    iframe.sandbox.add('allow-popups', 'allow-popups-to-escape-sandbox');
    iframe.srcdoc = result.searchSuggestionsHtml;
    suggestionsHost.appendChild(iframe);
  }
}

let preparingModel = false;
let modelStatusRequest = 0;

function renderModelProgress(active: boolean, percent?: number): void {
  const progress = byId<HTMLProgressElement>('nano-progress');
  const label = byId('nano-percent');
  progress.hidden = !active;
  label.hidden = !active || percent === undefined;
  if (percent === undefined) {
    progress.removeAttribute('value');
    label.textContent = '';
  } else {
    progress.value = percent;
    label.textContent = `${percent}%`;
  }
}

async function refreshModelStatus(options?: { trackDownload: boolean; error?: string }): Promise<void> {
  if (preparingModel) return;
  const request = ++modelStatusRequest;
  const readiness = await getDeviceModelReadiness();
  if (preparingModel || request !== modelStatusRequest) return;
  const downloadable = readiness.availability === 'downloadable' ||
    readiness.availability === 'after-download';
  const downloading = readiness.availability === 'downloading';
  const ready = readiness.readyForOffline;
  byId('setup-ai').toggleAttribute('data-model-ready', ready);
  byId('setup-ai-title').textContent = ready ? 'You’re all set!' : 'On-device AI';
  byId('nano-short-status').textContent = ready
    ? 'Ready' : downloadable ? 'Available' : downloading ? 'Downloading' : 'Unavailable';
  byId('nano-status').textContent = ready
    ? 'You can check purchases offline.'
    : options?.error ?? (downloadable
      ? 'Download Gemini Nano for checkout checks on this computer.'
      : downloading
        ? 'Chrome is downloading the model.'
        : 'On-device AI is unavailable in this browser. You can keep using SpendPause.');
  const download = byId<HTMLButtonElement>('btn-prepare-nano');
  download.hidden = ready || (!downloadable && !downloading);
  download.textContent = downloading ? 'Show progress' : 'Download model';
  download.dataset.downloading = String(downloading);
  renderModelProgress(downloading);
  const finish = byId('btn-setup-finish');
  finish.textContent = downloading ? 'Continue for now' : downloadable ? 'Do this later' : 'Open SpendPause';
  finish.classList.toggle('primary', !downloading && !downloadable);
  finish.classList.toggle('ghost', downloading || downloadable);
  if (downloading && options?.trackDownload !== false && navigator.userActivation?.isActive) {
    void trackModelDownload(true);
  }
}

async function trackModelDownload(alreadyDownloading: boolean): Promise<void> {
  if (preparingModel) return;
  preparingModel = true;
  byId('btn-prepare-nano').hidden = true;
  byId('nano-short-status').textContent = 'Downloading';
  byId('btn-setup-finish').textContent = 'Continue for now';
  const status = byId('nano-status');
  const downloading = 'Downloading Gemini Nano…';
  status.textContent = alreadyDownloading ? 'Waiting for download progress…' : 'Starting download…';
  renderModelProgress(true);
  let error: string | undefined;
  try {
    await prepareOnDeviceModel((percent) => {
      if (!Number.isFinite(percent)) return;
      const wholePercent = Math.floor(Math.max(0, Math.min(100, percent)));
      const message = wholePercent === 100 ? 'Getting the model ready…' : downloading;
      if (status.textContent !== message) status.textContent = message;
      renderModelProgress(true, wholePercent);
    });
  } catch {
    error = alreadyDownloading ? 'Couldn’t show progress. Try again.' : 'The download didn’t finish. Try again.';
  } finally {
    preparingModel = false;
  }
  await refreshModelStatus({ trackDownload: false, error });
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
  byId('btn-settings').addEventListener('click', () => setView('settings'));
  byId('btn-overview').addEventListener('click', () => setView('overview'));
  const settings = await chrome.storage.local.get([APPEARANCE_KEY, ONBOARDING_COMPLETE_KEY]);
  byId('btn-setup-start').addEventListener('click', () => showSetupStep('account'));
  byId('btn-setup-account-next').addEventListener('click', () => showSetupStep('theme'));
  byId('btn-setup-theme-next').addEventListener('click', () => showSetupStep('ai'));
  byId('btn-setup-back').addEventListener('click', () => {
    const current = setupStep ? setupSteps.indexOf(setupStep) : 0;
    if (current > 0) showSetupStep(setupSteps[current - 1]);
  });
  byId('btn-setup-skip').addEventListener('click', () => void finishSetup());
  byId('btn-setup-finish').addEventListener('click', () => void finishSetup());
  applyAppearance(settings[APPEARANCE_KEY]);
  for (const radio of document.querySelectorAll<HTMLInputElement>('input[name="appearance"]')) {
    radio.addEventListener('change', async () => {
      if (!radio.checked) return;
      applyAppearance(radio.value);
      await chrome.storage.local.set({ [APPEARANCE_KEY]: radio.value });
    });
  }

  const prefs = await getPreferences();
  const cloudToggle = byId<HTMLInputElement>('toggle-cloud-fallback');
  cloudToggle.checked = prefs.cloudFallbackOptIn;
  cloudToggle.addEventListener('change', async () => {
    await savePreferences({ cloudFallbackOptIn: cloudToggle.checked });
  });

  const enable = byId<HTMLButtonElement>('btn-enable-store');
  enable.addEventListener('click', async () => {
    const origin = allowStoreOrigin;
    if (!origin) return;
    enable.disabled = true;
    try {
      const local = origin.startsWith('http://');
      const granted = local || await chrome.permissions.request({ origins: [`${origin}/*`] });
      if (!granted) return;
      await setOriginEnabled(origin, true);
      const tab = await getActiveTab();
      if (tab?.url && new URL(tab.url).origin === origin) await triggerActiveTabCheck();
      await renderLiveCheckoutCard();
    } catch {
      byId('active-store-label').textContent = 'Couldn’t enable this store. Try again.';
    } finally {
      enable.disabled = false;
    }
  });

  byId('btn-check-now').addEventListener('click', async () => {
    await triggerActiveTabCheck();
    await renderLiveCheckoutCard();
  });

  byId('btn-disable-store').addEventListener('click', async () => {
    const tab = await getActiveTab();
    if (!tab?.url) return;
    await setOriginEnabled(new URL(tab.url).origin, false);
    await renderLiveCheckoutCard();
    if (!enable.classList.contains('hidden')) enable.focus();
  });

  const auth = byId<HTMLFormElement>('auth-signed-out');
  const signIn = byId<HTMLButtonElement>('btn-signin');
  const signUp = byId<HTMLButtonElement>('btn-signup');
  const password = byId<HTMLInputElement>('auth-password');
  const passwordToggle = byId<HTMLButtonElement>('btn-toggle-password');
  passwordToggle.addEventListener('click', () => setPasswordVisible(password.type === 'password'));
  const authSection = byId<HTMLDetailsElement>('auth-section');
  authSection.addEventListener('toggle', () => {
    if (!authSection.open) setPasswordVisible(false);
  });
  auth.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (signIn.disabled) return;
    setPasswordVisible(false);
    const create = (event as SubmitEvent).submitter === signUp;
    const email = byId<HTMLInputElement>('auth-email').value.trim();
    const status = byId('auth-status');
    if (create && password.value.length < 6) {
      status.textContent = 'Use at least 6 characters for your password.';
      password.focus();
      return;
    }
    signIn.disabled = signUp.disabled = passwordToggle.disabled = true;
    status.textContent = create ? 'Creating your account…' : 'Signing in…';
    try {
      await signInWithEmail(email, password.value, create);
      password.value = '';
      status.textContent = 'Signed in. Turn on sharing on your phone to see your budget here.';
      await Promise.all([renderAuthState(), renderBudgetSummary(), renderPausedItems(), renderLiveCheckoutCard()]);
      if (setupStep === 'account') showSetupStep('theme');
      else if (!setupStep && byId<HTMLDetailsElement>('auth-section').open) byId('btn-sync-now').focus();
    } catch {
      const profile = await getStoredAuthProfile();
      if (profile?.email?.toLowerCase() === email.toLowerCase()) {
        password.value = '';
        status.textContent = 'Signed in. You can sync your budget later in Settings.';
        await Promise.all([renderAuthState(), renderBudgetSummary()]);
        return;
      }
      status.textContent = create ? 'Couldn’t create an account. Check your details and try again.'
        : 'Couldn’t sign in. Check your email and password.';
    } finally {
      signIn.disabled = signUp.disabled = passwordToggle.disabled = false;
    }
  });

  byId('btn-signout').addEventListener('click', async () => {
    await signOutAccount();
    byId('auth-status').textContent = 'Signed out.';
    await Promise.all([renderAuthState(), renderBudgetSummary(), renderPausedItems(), renderLiveCheckoutCard()]);
    byId('auth-email').focus();
  });

  byId('btn-sync-now').addEventListener('click', async () => {
    const status = byId('auth-status');
    status.textContent = 'Syncing…';
    try {
      const summary = await refreshBudgetSummaryFromFirestore();
      status.textContent = summary?.sharingEnabled
        ? 'Budget synced.'
        : 'Turn on Share with Chrome on your phone, then sync again.';
      await Promise.all([renderBudgetSummary(), renderPausedItems(), renderLiveCheckoutCard()]);
    } catch {
      status.textContent = 'Couldn’t sync. Check your connection and try again.';
    }
  });

  const aiSection = byId<HTMLDetailsElement>('ai-section');
  aiSection.addEventListener('toggle', () => {
    if (aiSection.open) void refreshModelStatus();
  });
  const developer = byId<HTMLDetailsElement>('developer-section');
  developer.hidden = !__SPENDPAUSE_IS_DEV__;
  developer.addEventListener('toggle', async () => {
    if (!developer.open || !__SPENDPAUSE_IS_DEV__) return;
    const result = await verifyAppCheckToken();
    byId('appcheck-status').textContent = result.ok ? 'ready' : 'unavailable';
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

  const download = byId<HTMLButtonElement>('btn-prepare-nano');
  download.addEventListener('click', () => {
    void trackModelDownload(download.dataset.downloading === 'true');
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

  chrome.storage.onChanged.addListener(async (changes, area) => {
    if (area !== 'local') return;
    if (changes[ONBOARDING_COMPLETE_KEY]?.newValue === true) leaveSetup();
    if (changes[APPEARANCE_KEY]) applyAppearance(changes[APPEARANCE_KEY].newValue);
    if (changes.spendpause_live_checkout) {
      await renderLiveCheckoutCard();
    }
    if (changes.spendpause_last_search_result) {
      await renderOnlineSearchResult();
    }
    if (changes.spendpause_auth_profile) {
      await Promise.all([renderAuthState(), renderBudgetSummary()]);
    }
    if (changes.spendpause_paused_items) {
      await renderPausedItems();
    }
    if (changes.spendpause_budget_summary) {
      await Promise.all([renderBudgetSummary(), renderLiveCheckoutCard()]);
    }
  });

  await renderAuthState();
  const completion = await chrome.storage.local.get(ONBOARDING_COMPLETE_KEY);
  if (completion[ONBOARDING_COMPLETE_KEY] === true) setView('overview');
  else openSetup();

  await Promise.all([
    renderBudgetSummary(),
    renderPausedItems(),
    renderOnlineSearchResult(),
  ]);
  await triggerActiveTabCheck();
  await renderLiveCheckoutCard();
}

void init().catch(() => {
  if (!setupStep) {
    setView('overview');
    byId('active-store-label').textContent = 'Couldn’t load this tab. Reopen SpendPause to try again.';
  }
});
