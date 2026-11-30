import {
  analyzeCheckoutWithFirebaseAI,
  findCheaperOptionsWithSearch,
  getDeviceModelReadiness,
  verifyAppCheckToken,
} from '../ai/hybridAiService';
import { estimateCheckoutImpact } from '../core/budgetEstimate';
import { normalizeCurrencyCode } from '../core/money';
import { ONBOARDING_COMPLETE_KEY } from '../core/onboarding';
import { checkoutSearchTitle, needsSearchProduct } from '../core/priceSearch';
import { sanitizeCheckoutItems, sanitizeCheckoutPayload } from '../core/sanitizer';
import type { PausedPurchaseItem } from '../core/types';
import {
  getCachedBudgetSummary,
  getPreferences,
  isOriginEnabled,
  refreshBudgetSummaryFromFirestore,
  savePausedPurchaseItem,
} from '../sync/firebaseSync';

// Open Side Panel when user clicks extension action icon
chrome.sidePanel
  .setPanelBehavior({ openPanelOnActionClick: true })
  .catch((err) => console.error('Failed to set sidePanel behavior:', err));

chrome.runtime.onInstalled.addListener(async ({ reason }) => {
  try {
    if (reason !== 'install' && reason !== 'update') return;
    const saved = await chrome.storage.local.get(ONBOARDING_COMPLETE_KEY);
    if (typeof saved[ONBOARDING_COMPLETE_KEY] === 'boolean') return;
    const freshInstall = reason === 'install';
    await chrome.storage.local.set({ [ONBOARDING_COMPLETE_KEY]: !freshInstall });
    if (freshInstall) {
      await chrome.tabs.create({ url: chrome.runtime.getURL('sidepanel.html') });
    }
  } catch (error) {
    console.warn('Could not open first-run setup:', error);
  }
});

async function injectIntoTab(tabId: number, url: string, manual = false): Promise<boolean> {
  if (!url.startsWith('http://') && !url.startsWith('https://')) return false;
  try {
    const origin = new URL(url).origin;
    const enabled = await isOriginEnabled(origin);
    if (!enabled) return false;
    if (!origin.startsWith('http://localhost') && !origin.startsWith('http://127.0.0.1')) {
      const hasPerm = await chrome.permissions.contains({ origins: [`${origin}/*`] });
      if (!hasPerm) return false;
    }
    await chrome.scripting.executeScript({
      target: { tabId, allFrames: !manual },
      files: ['content.js'],
    });
    if (manual) {
      await chrome.scripting.executeScript({
        target: { tabId },
        func: () => (window as Window & {
          __SPENDPAUSE_EVALUATE__?: (force: boolean) => Promise<void>;
        }).__SPENDPAUSE_EVALUATE__?.(true),
      });
    }
    return true;
  } catch {
    return false;
  }
}

// Automatically inject the checkout card on navigation & SPA URL updates for enabled stores
chrome.tabs.onUpdated.addListener(async (tabId, changeInfo, tab) => {
  if ((changeInfo.status === 'complete' || changeInfo.url) && tab.url) {
    await injectIntoTab(tabId, tab.url);
  }
});

chrome.tabs.onActivated.addListener(async ({ tabId }) => {
  try {
    const tab = await chrome.tabs.get(tabId);
    if (tab.url) {
      await injectIntoTab(tabId, tab.url);
    }
  } catch {
    // Tab may have closed
  }
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || typeof message.type !== 'string') {
    return false;
  }

  (async () => {
    try {
      switch (message.type) {
        case 'GET_STORE_ENABLED': {
          const origin = String(message.origin || '');
          let enabled = await isOriginEnabled(origin);
          if (!enabled && sender.tab?.url) {
            try {
              const tabOrigin = new URL(sender.tab.url).origin;
              enabled = await isOriginEnabled(tabOrigin);
            } catch {
              // ignore invalid URL
            }
          }
          const { cloudFallbackOptIn } = await getPreferences();
          sendResponse({ ok: true, enabled, cloudFallbackOptIn });
          return;
        }

        case 'INJECT_ACTIVE_TAB': {
          const tabId = Number(message.tabId);
          const url = String(message.url || '');
          const ok = Number.isFinite(tabId) && Boolean(url)
            && await injectIntoTab(tabId, url, message.manual === true);
          sendResponse({ ok });
          return;
        }

        case 'CHECK_PURCHASE': {
          const prefs = await getPreferences();
          const allowCloudFallback =
            typeof message.allowCloudFallback === 'boolean'
              ? message.allowCloudFallback
              : prefs.cloudFallbackOptIn;

          const payload = sanitizeCheckoutPayload(message.payload ?? {});
          const checked = await analyzeCheckoutWithFirebaseAI({
            rawPayload: { ...payload },
            allowCloudFallback,
            forceMode: message.forceMode,
          });

          const isCart = message.cartSubtotal === true &&
            /\/cart\/?$/i.test(URL.parse(message.pageUrl || '')?.pathname ?? '') &&
            payload.subtotalMinor !== null && payload.subtotalMinor > 0;
          const parsed = isCart ? {
            ...checked,
            isCheckout: true,
            cartSubtotal: true,
            amountMinor: payload.subtotalMinor,
            currency: payload.currency,
            needsManualTotal: false,
          } : checked;

          const summary =
            (await refreshBudgetSummaryFromFirestore().catch(() => null)) ??
            (await getCachedBudgetSummary());

          const effectiveAmountMinor =
            typeof message.manualAmountMinor === 'number'
              ? message.manualAmountMinor
              : parsed.amountMinor;

          const impact =
            effectiveAmountMinor !== null && !parsed.needsManualTotal
              ? await estimateCheckoutImpact({
                  summary,
                  purchaseAmountMinor: effectiveAmountMinor,
                  purchaseCurrency: parsed.currency,
                  suggestedCategory: parsed.suggestedCategory,
                })
              : null;

          // Keep the side panel in sync when a new check replaces an earlier result.
          const pageUrl = sender.tab?.url || message.pageUrl || '';
          const embedded = (sender.frameId ?? 0) > 0;
          if (sender.tab?.id !== undefined && parsed.isCheckout === false && message.manual !== true) {
            const { spendpause_live_checkout: previous } =
              await chrome.storage.local.get('spendpause_live_checkout');
            if (!embedded && previous?.tabId === sender.tab.id && previous.url === pageUrl && !previous.embedded) {
              await chrome.storage.local.remove('spendpause_live_checkout');
            }
          } else if (sender.tab?.id !== undefined) {
            await chrome.storage.local.set({
              spendpause_live_checkout: {
                tabId: sender.tab.id,
                url: pageUrl,
                embedded,
                checkedAt: new Date().toISOString(),
                parsed,
                impact,
                items: sanitizeCheckoutItems(message.items),
              },
            });
          }

          const renderedInTopFrame = embedded && parsed.isCheckout !== false && sender.tab?.id !== undefined
            ? await chrome.tabs.sendMessage(sender.tab.id, {
                type: 'SHOW_EMBEDDED_CHECKOUT',
                url: pageUrl,
                fingerprint: message.fingerprint,
                parsed,
                impact,
                items: sanitizeCheckoutItems(message.items),
              }, { frameId: 0 }).then((reply) => reply?.ok === true, () => false)
            : false;
          sendResponse({ ok: true, parsed, impact, summary, renderedInTopFrame });
          return;
        }

        case 'RECALCULATE_MANUAL_TOTAL': {
          const summary = await getCachedBudgetSummary();
          const amountMinor = Number(message.amountMinor);
          const currency = String(message.currency || 'GHS');
          const suggestedCategory = String(message.suggestedCategory || 'Shopping');

          const impact = await estimateCheckoutImpact({
            summary,
            purchaseAmountMinor: amountMinor,
            purchaseCurrency: currency,
            suggestedCategory,
          });

          if (sender.tab?.id !== undefined) {
            const stored = await chrome.storage.local.get('spendpause_live_checkout');
            const prev = stored.spendpause_live_checkout as Record<string, any> | undefined;
            if (prev && prev.tabId === sender.tab.id && prev.url === message.pageUrl && prev.parsed) {
              await chrome.storage.local.set({
                spendpause_live_checkout: {
                  ...prev,
                  checkedAt: new Date().toISOString(),
                  parsed: {
                    ...prev.parsed,
                    amountMinor,
                    currency,
                    needsManualTotal: false,
                    inferenceSource: 'MANUAL',
                    sourceLabel: 'Entered manually',
                    modelName: null,
                    fallbackReason: undefined,
                  },
                  impact,
                },
              });
            }
          }

          sendResponse({ ok: true, impact, summary });
          return;
        }

        case 'PAUSE_ITEM_24H': {
          const now = new Date();
          const remindAt = new Date(now.getTime() + 24 * 60 * 60 * 1000);
          const item: Omit<PausedPurchaseItem, 'ownerUid'> = {
            id: `pause_${crypto.randomUUID()}`,
            title: String(message.title || 'Paused item').slice(0, 160),
            merchant: String(message.merchant || 'Online Store').slice(0, 80),
            amountMinor: Math.max(0, Math.round(Number(message.amountMinor) || 0)),
            currency: String(message.currency || 'GHS').toUpperCase().slice(0, 3),
            category: String(message.category || 'Shopping').slice(0, 60),
            status: 'waiting',
            sourceClient: 'chrome',
            inferenceSource: message.inferenceSource || 'ON_DEVICE',
            modelName: message.modelName ?? null,
            productUrl:
              typeof message.productUrl === 'string' &&
              message.productUrl.startsWith('http')
                ? message.productUrl.slice(0, 512)
                : null,
            createdAt: now.toISOString(),
            remindAt: remindAt.toISOString(),
            updatedAt: now.toISOString(),
          };

          const result = await savePausedPurchaseItem(item);
          sendResponse({ ok: true, ...result });
          return;
        }

        case 'FIND_CHEAPER_OPTION': {
          if (sender.tab?.windowId !== undefined) {
            void chrome.sidePanel.open({ windowId: sender.tab.windowId }).catch(() => {});
          }
          const items = sanitizeCheckoutItems(message.items);
          const item = items[0];
          const productTitle = item?.title ?? String(message.productTitle || '');
          const currency = item?.currency ?? normalizeCurrencyCode(String(message.currency || 'GHS'));
          const amountMinor = item ? item.amountMinor : typeof message.amountMinor === 'number' ? message.amountMinor : null;
          if (items.length > 1 || needsSearchProduct(productTitle)) {
            await chrome.storage.local.set({ spendpause_price_search_draft: { currency, amountMinor, items } });
            sendResponse({ ok: true, needsProduct: true, chooseItem: items.length > 1 });
            return;
          }
          await chrome.storage.local.remove('spendpause_price_search_draft');
          const searchResult = await findCheaperOptionsWithSearch({
            productTitle: checkoutSearchTitle(productTitle, sender.tab?.url ?? ''),
            currency,
            currentAmountMinor: amountMinor,
          });
          await chrome.storage.local.set({
            spendpause_last_search_result: searchResult,
          });
          sendResponse({ ok: true, searchResult });
          return;
        }

        case 'GET_RUNTIME_DIAGNOSTICS': {
          const readiness = await getDeviceModelReadiness();
          const appCheck = await verifyAppCheckToken();
          sendResponse({ ok: true, readiness, appCheck });
          return;
        }

        default:
          sendResponse({ ok: false, error: `Unknown message type: ${message.type}` });
      }
    } catch (err) {
      sendResponse({
        ok: false,
        error: err instanceof Error ? err.message : String(err),
      });
    }
  })();

  return true;
});
