import {
  analyzeCheckoutWithFirebaseAI,
  ensureFirebaseRuntime,
  findCheaperOptionsWithSearch,
  getDeviceModelReadiness,
  prepareOnDeviceModel,
  verifyAppCheckToken,
} from '../ai/hybridAiService';
import { refreshCloudModels } from '../config/aiModelConfig';
import { checkoutAiMode, checkoutModelLabel } from '../core/checkoutAiPresentation';
import { estimateCheckoutImpact } from '../core/budgetEstimate';
import { calculateBudgetImpact } from '../core/budgetMath';
import { ONBOARDING_COMPLETE_KEY } from '../core/onboarding';
import { formatMinorUnits, normalizeCurrencyCode, parseCurrencyAmountToMinor } from '../core/money';
import { checkoutSearchTitle, needsSearchProduct, parsePriceSearchText, searchSourceUrl, type PriceSearchDraft } from '../core/priceSearch';
import type {
  BudgetImpactProjection,
  BudgetSummarySync,
  CheckoutLineItem,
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
  items?: CheckoutLineItem[];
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
    : formatMinorUnits(summary.trackedBalanceMinor, summary.currency);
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
  const storeName = byId('active-store-name');
  const mode = byId('live-ai-mode');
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
    label.hidden = false;
    storeName.hidden = true;
    mode.hidden = true;
    enable.hidden = true;
    byId('btn-check-now').classList.add('hidden');
    storeControls.classList.add('hidden');
    body.classList.add('hidden');
    source.classList.add('hidden');
    return;
  }

  const [enabled, hasPermission, stored, summary, prefs] = await Promise.all([
    isOriginEnabled(origin),
    local ? true : chrome.permissions.contains({ origins: [`${origin}/*`] }),
    chrome.storage.local.get('spendpause_live_checkout'),
    getCachedBudgetSummary(),
    getPreferences(),
  ]);
  if (refresh !== checkoutRefresh) return;
  const allowed = enabled && hasPermission;
  allowStoreOrigin = allowed ? null : origin;
  enable.hidden = allowed;
  storeControls.classList.toggle('hidden', !allowed);
  byId('btn-check-now').classList.toggle('hidden', !allowed);
  byId('btn-disable-store').classList.toggle('hidden', !allowed);
  const live = stored.spendpause_live_checkout as LiveCheckoutSnapshot | undefined;
  const hasResult = allowed && live?.tabId === tab?.id && live?.url === tab?.url;

  storeName.textContent = page!.hostname.replace(/^www\./, '');
  storeName.hidden = false;
  mode.textContent = checkoutAiMode(prefs.cloudFallbackOptIn);
  mode.hidden = false;
  label.textContent = allowed ? 'Looking for a checkout total…' : 'Let SpendPause read your checkout total.';
  label.hidden = hasResult;
  body.classList.toggle('hidden', !hasResult);
  source.classList.toggle('hidden', !hasResult);
  if (!hasResult || !live) return;

  const parsed = { ...live.parsed, currency: normalizeCurrencyCode(live.parsed.currency) };
  const impact = parsed.amountMinor === null || parsed.needsManualTotal ? null : await estimateCheckoutImpact({
    summary, purchaseAmountMinor: parsed.amountMinor,
    purchaseCurrency: parsed.currency, suggestedCategory: parsed.suggestedCategory,
  });
  if (refresh !== checkoutRefresh) return;
  source.textContent = parsed.sourceLabel;
  const items = live.items ?? [];
  const signature = JSON.stringify([tab?.id, live.url, parsed, summary, items]);
  if (renderedCheckout === signature) return;
  renderedCheckout = signature;

  const model = checkoutModelLabel(parsed);
  const needsTotal = parsed.needsManualTotal || parsed.amountMinor === null;
  const total = parsed.amountMinor === null ? '' : formatMinorUnits(parsed.amountMinor, parsed.currency);
  const remaining = impact?.projectedAfterBillsAndPurchaseMinor;
  const remainingBalance = impact && remaining != null ? formatMinorUnits(remaining, impact.currency) : '';
  const category = impact?.matchedCategory;
  const note = impact?.hasBudgetSummary ? impact.staleReason : null;

  body.innerHTML = `
    ${needsSearchProduct(parsed.productTitle) ? '' : `<p><strong>${escapeHtml(parsed.productTitle)}</strong></p>`}
    ${needsTotal ? `
      <form id="live-total-form" class="field-group" aria-label="Enter checkout total">
        <label for="live-total">Confirm checkout total</label>
        <input id="live-total" name="total" inputmode="decimal" type="text" value="${escapeHtml(total)}" required />
        <button type="submit" class="btn primary">Confirm total</button>
      </form>` : `
      <div>
        <p class="metric-label">${parsed.cartSubtotal ? 'Cart subtotal · before tax and fees' : 'Checkout total'}</p>
        <p class="big-amount checkout-amount">${escapeHtml(total)}</p>
        ${impact?.conversionEstimated ? `<p class="muted">Estimated in ${escapeHtml(impact.currency)} · ${escapeHtml(formatMinorUnits(impact.purchaseAmountMinor, impact.currency))}</p>` : ''}
        ${remainingBalance ? `<p class="muted">${parsed.cartSubtotal ? 'Estimated after subtotal and bills' : 'After purchase and tracked bills'} <strong class="${(remaining ?? 0) < 0 ? 'danger' : ''}">${escapeHtml(remainingBalance)}</strong></p>` : ''}
      </div>`}
    ${!needsTotal && category ? `<p class="${category.overLimitByMinor > 0 ? 'inline-note danger' : 'muted'}">
      ${escapeHtml(formatMinorUnits(Math.abs(category.remainingAfterMinor), impact!.currency))}
      ${category.overLimitByMinor > 0 ? 'over' : 'left in'} your ${escapeHtml(category.name)} limit
    </p>` : ''}
    ${note ? `<p class="inline-note">${escapeHtml(note)}</p>` : ''}
    ${model ? `<p class="muted">${escapeHtml(model)}</p>` : ''}
    ${model && parsed.fallbackReason ? `<p class="muted">${escapeHtml(parsed.fallbackReason)}</p>` : ''}
    ${needsTotal ? '' : `<div class="checkout-actions">
      ${parsed.cartSubtotal ? '' : '<button id="btn-live-pause" type="button" class="btn primary">Wait 24 hours</button>'}
      <button id="btn-live-cheaper" type="button" class="btn secondary">Find lower prices</button>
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
        parsed: { ...parsed, ...value, needsManualTotal: false, inferenceSource: 'MANUAL', sourceLabel: 'Entered manually', modelName: null, fallbackReason: undefined },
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
      feedback.textContent = saved.synced ? 'Synced to SpendPause. Open Paused purchases on your phone.' : 'Paused in Chrome · Waiting to sync to your phone.';
      await renderPausedItems();
    } catch {
      feedback.textContent = 'Couldn’t pause this purchase. Try again.';
      pause.disabled = false;
    }
  });

  const search = document.querySelector<HTMLButtonElement>('#btn-live-cheaper');
  search?.addEventListener('click', async () => {
    search.disabled = true;
    feedback.textContent = '';
    try {
      const item = items[0];
      const title = item?.title ?? parsed.productTitle;
      const draft = { currency: item?.currency ?? parsed.currency, amountMinor: item ? item.amountMinor : parsed.amountMinor, items };
      if (items.length > 1 || needsSearchProduct(title)) {
        await chrome.storage.local.set({ spendpause_price_search_draft: draft });
        showPriceSearchDraft(draft);
        focusPriceSearch(items.length > 1 ? 'price-search-item-0' : 'price-search-product');
      } else {
        await searchForPrices(checkoutSearchTitle(title, live.url), draft);
      }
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

let priceSearchDraft: PriceSearchDraft | null = null;
let searchingPrices = false;

function focusPriceSearch(id = 'search-title'): void {
  if (byId('overview-view').hidden) return;
  byId('search-section').scrollIntoView({ block: 'start' });
  byId(id).focus({ preventScroll: true });
}

function showPriceSearchDraft(draft: PriceSearchDraft): void {
  priceSearchDraft = draft;
  byId('search-section').hidden = false;
  byId('price-search-change-item').hidden = true;
  const form = byId('price-search-form');
  const picker = byId('price-search-picker');
  const choices = byId('price-search-items');
  const items = draft.items ?? [];
  picker.hidden = items.length < 2;
  if (form.hidden) byId<HTMLInputElement>('price-search-product').value = '';
  form.hidden = !picker.hidden;
  choices.replaceChildren();
  if (!picker.hidden) {
    for (const [index, item] of items.entries()) {
      const choice = document.createElement('button');
      choice.type = 'button';
      choice.id = `price-search-item-${index}`;
      choice.className = 'btn price-search-choice';
      const title = document.createElement('span');
      title.textContent = item.title;
      const arrow = document.createElement('span');
      arrow.className = 'price-search-choice-arrow';
      arrow.setAttribute('aria-hidden', 'true');
      arrow.textContent = '›';
      choice.append(title, arrow);
      if (item.amountMinor !== null) {
        const price = document.createElement('span');
        price.className = 'offer-price';
        price.textContent = formatMinorUnits(item.amountMinor, item.currency);
        choice.append(price);
      }
      choice.addEventListener('click', () => {
        void searchForPrices(item.title, { currency: item.currency, amountMinor: item.amountMinor, items });
      });
      choices.append(choice);
    }
  }
  byId('price-search-status').hidden = true;
  byId('search-results').replaceChildren();
  byId('search-suggestions-host').replaceChildren();
}

async function searchForPrices(productTitle: string, draft: PriceSearchDraft): Promise<void> {
  if (searchingPrices) return;
  searchingPrices = true;
  const section = byId('search-section');
  section.hidden = false;
  byId('price-search-form').hidden = true;
  byId('price-search-picker').hidden = true;
  byId('price-search-change-item').hidden = true;
  byId('search-suggestions-host').replaceChildren();
  byId('search-results').replaceChildren();
  const status = byId('price-search-status');
  status.classList.remove('sr-only');
  status.textContent = draft.amountMinor === null ? 'Looking for this item…' : 'Looking for lower prices…';
  status.hidden = false;
  focusPriceSearch();
  try {
    await chrome.storage.local.remove('spendpause_price_search_draft');
    const result = await findCheaperOptionsWithSearch({ productTitle, currency: draft.currency, currentAmountMinor: draft.amountMinor });
    await chrome.storage.local.set({ spendpause_last_search_result: { ...result, checkoutItems: draft.items } });
    searchingPrices = false;
    await renderOnlineSearchResult();
  } catch {
    status.textContent = 'Couldn’t search for prices. Try again.';
    status.hidden = false;
  } finally {
    searchingPrices = false;
  }
}

async function renderOnlineSearchResult(): Promise<void> {
  if (searchingPrices) return;
  const stored = await chrome.storage.local.get(['spendpause_last_search_result', 'spendpause_price_search_draft']);
  if (searchingPrices) return;
  const draft = stored.spendpause_price_search_draft as PriceSearchDraft | undefined;
  if (draft) {
    showPriceSearchDraft(draft);
    return;
  }
  priceSearchDraft = null;
  byId('price-search-form').hidden = true;
  byId('price-search-picker').hidden = true;
  byId('price-search-change-item').hidden = true;
  const result = stored.spendpause_last_search_result as OnlineAlternativesResult | undefined;
  const section = byId('search-section');
  const container = byId('search-results');
  const suggestionsHost = byId('search-suggestions-host');
  const status = byId('price-search-status');
  section.hidden = !result;
  status.hidden = !result;
  status.textContent = result?.errorMessage ? 'Couldn’t search for prices right now.' : '';
  status.classList.toggle('sr-only', Boolean(result && !result.errorMessage));
  suggestionsHost.replaceChildren();
  container.replaceChildren();
  if (!result) return;
  const legacy = result.request ? null : result.query.match(/^Cheaper alternatives or lower prices for "([^"]+)" compared to ([A-Z]{3}) (\d+(?:\.\d+)?)$/);
  const request = result.request ?? (legacy ? { productTitle: legacy[1], currency: legacy[2], amountMinor: Math.round(Number(legacy[3]) * 100) } : null);
  if (request && needsSearchProduct(request.productTitle)) {
    showPriceSearchDraft(request);
    return;
  }
  const draftForResult = request ? { currency: request.currency, amountMinor: request.amountMinor, items: result.checkoutItems } : null;
  if (draftForResult && (draftForResult.items?.length ?? 0) > 1) {
    priceSearchDraft = draftForResult;
    byId('price-search-change-item').hidden = false;
  }

  if (result.errorMessage) {
    if (request && draftForResult) {
      const retry = document.createElement('button');
      retry.type = 'button';
      retry.className = 'btn secondary';
      retry.textContent = 'Retry search';
      retry.addEventListener('click', () => {
        void searchForPrices(request.productTitle, draftForResult);
      });
      container.append(retry);
    }
    return;
  }

  if (request) {
    const product = document.createElement('div');
    product.className = 'search-product';
    const title = document.createElement('p');
    title.textContent = request.productTitle;
    product.append(title);
    if (request.amountMinor !== null) {
      const reference = document.createElement('p');
      reference.className = 'search-reference';
      reference.textContent = `Your item price ${formatMinorUnits(request.amountMinor, request.currency)}`;
      product.append(reference);
    }
    container.append(product);
  }
  const parsedBlocks = parsePriceSearchText(result.summaryText, result.citations);
  const blocks = parsedBlocks.filter((block) => {
    if (block.kind === 'text') return true;
    if (!block.listingUrl) return false;
    if (!request) return true;
    const amount = parseCurrencyAmountToMinor(block.price, request.currency);
    return amount?.currency === request.currency &&
      (request.amountMinor === null || amount.amountMinor < request.amountMinor);
  });
  const hasOffers = blocks.some((block) => block.kind === 'offer');
  const hasUnverifiedOffers = !hasOffers && parsedBlocks.some((block) => block.kind === 'offer');
  status.textContent = hasOffers ? 'Price search complete.' : 'No verified listings found.';
  const empty = document.createElement('div');
  if (!hasOffers) {
    empty.className = 'price-offer price-empty';
    const title = document.createElement('h3');
    title.textContent = request?.amountMinor != null ? 'No verified lower prices' : 'No verified listings';
    empty.append(title);
    container.append(empty);
  }
  for (const block of blocks) {
    if (block.kind === 'text') {
      if (hasUnverifiedOffers) continue;
      const summary = document.createElement('p');
      summary.className = 'muted';
      summary.textContent = block.text;
      (hasOffers ? container : empty).append(summary);
      continue;
    }
    const offer = document.createElement('article');
    offer.className = 'price-offer';
    const title = document.createElement('h3');
    title.textContent = block.title;
    offer.append(title);
    for (const [value, style] of [[block.price, 'offer-price'], [block.note, 'muted']]) {
      if (!value) continue;
      const detail = document.createElement('p');
      detail.className = style;
      detail.textContent = value;
      offer.append(detail);
    }
    const url = block.listingUrl ? searchSourceUrl(block.listingUrl) : null;
    if (!url) continue;
    const link = document.createElement('a');
    link.className = 'offer-link';
    link.href = url.href;
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    const label = document.createElement('p');
    label.className = 'offer-link-label';
    label.textContent = 'View listing ↗';
    offer.append(label);
    link.append(offer);
    container.append(link);
  }
  const sources = document.createElement('ul');
  sources.className = 'sources';
  for (const source of result.sources) {
    const url = searchSourceUrl(source.uri);
    if (!url) continue;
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
  if (sources.childElementCount) {
    const references = document.createElement('div');
    const heading = document.createElement('p');
    heading.className = 'muted';
    heading.textContent = 'Sources';
    references.append(heading, sources);
    container.append(references);
  }

  if (result.searchSuggestionsHtml) {
    const iframe = document.createElement('iframe');
    iframe.title = 'Google Search suggestions';
    iframe.className = 'suggestions-frame';
    iframe.sandbox.add('allow-popups', 'allow-popups-to-escape-sandbox');
    iframe.srcdoc = '<!doctype html><meta name="color-scheme" content="light dark"><style>body{margin:0;background:transparent}</style>' + result.searchSuggestionsHtml;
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

async function triggerActiveTabCheck(manual = false): Promise<boolean> {
  const tab = await getActiveTab();
  if (!tab?.id || !tab.url) return false;
  const response = await chrome.runtime.sendMessage({
    type: 'INJECT_ACTIVE_TAB',
    tabId: tab.id,
    url: tab.url,
    manual,
  });
  return response?.ok === true;
}

async function init(): Promise<void> {
  void Promise.resolve()
    .then(() => refreshCloudModels(ensureFirebaseRuntime().app))
    .catch((error) => console.warn('SpendPause could not initialize model configuration.', error));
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
    await renderLiveCheckoutCard();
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

  byId('price-search-form').addEventListener('submit', (event) => {
    event.preventDefault();
    const product = byId<HTMLInputElement>('price-search-product');
    const title = product.value.trim();
    if (!priceSearchDraft) return;
    if (needsSearchProduct(title) || !/[\p{L}\p{N}]/u.test(title)) {
      const status = byId('price-search-status');
      status.classList.remove('sr-only');
      status.textContent = 'Enter the name of the product.';
      status.hidden = false;
      product.focus();
      return;
    }
    void searchForPrices(title, priceSearchDraft);
  });
  byId('price-search-change-item').addEventListener('click', () => {
    if (!priceSearchDraft) return;
    showPriceSearchDraft(priceSearchDraft);
    focusPriceSearch('price-search-item-0');
  });

  const checkPage = byId<HTMLButtonElement>('btn-check-now');
  checkPage.addEventListener('click', async () => {
    checkPage.disabled = true;
    checkPage.textContent = 'Checking…';
    try {
      if (!await triggerActiveTabCheck(true)) throw new Error('Page access unavailable');
      await renderLiveCheckoutCard();
    } catch {
      const label = byId('active-store-label');
      label.textContent = 'Couldn’t check this page. Check store permissions and try again.';
      label.hidden = false;
    } finally {
      checkPage.disabled = false;
      checkPage.textContent = 'Check this page';
    }
  });

  byId('btn-disable-store').addEventListener('click', async () => {
    const tab = await getActiveTab();
    if (!tab?.url) return;
    await setOriginEnabled(new URL(tab.url).origin, false);
    await renderLiveCheckoutCard();
    if (!enable.hidden) enable.focus();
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
    if (changes.spendpause_last_search_result || changes.spendpause_price_search_draft) {
      await renderOnlineSearchResult();
      if (changes.spendpause_price_search_draft?.newValue && !searchingPrices) {
        focusPriceSearch(byId('price-search-picker').hidden ? 'price-search-product' : 'price-search-item-0');
      }
      else if (changes.spendpause_last_search_result?.newValue && !byId('search-section').hidden) {
        focusPriceSearch();
      }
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
