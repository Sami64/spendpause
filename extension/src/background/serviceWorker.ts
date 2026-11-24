import {
  analyzeCheckoutWithFirebaseAI,
  findCheaperOptionsWithSearch,
  getDeviceModelReadiness,
  verifyAppCheckToken,
} from '../ai/hybridAiService';
import { calculateBudgetImpact } from '../core/budgetMath';
import type { PausedPurchaseItem } from '../core/types';
import {
  getCachedBudgetSummary,
  getPreferences,
  isOriginEnabled,
  refreshBudgetSummaryFromFirestore,
  savePausedPurchaseItem,
  setOriginEnabled,
} from '../sync/firebaseSync';

// Open Side Panel when user clicks extension action icon
chrome.sidePanel
  .setPanelBehavior({ openPanelOnActionClick: true })
  .catch((err) => console.error('Failed to set sidePanel behavior:', err));

chrome.runtime.onInstalled.addListener(async () => {
  await getPreferences();
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || typeof message.type !== 'string') {
    return false;
  }

  // Rule #20: chrome.permissions.request must be called before any await
  if (message.type === 'REQUEST_STORE_PERMISSION') {
    const origin = String(message.origin || '');
    if (!origin.startsWith('http://') && !origin.startsWith('https://')) {
      sendResponse({ ok: false, error: 'Invalid origin' });
      return false;
    }
    const pattern = `${origin}/*`;
    chrome.permissions.request({ origins: [pattern] }, (granted) => {
      (async () => {
        if (granted) {
          await setOriginEnabled(origin, true);
          if (typeof message.tabId === 'number') {
            try {
              await chrome.scripting.executeScript({
                target: { tabId: message.tabId },
                files: ['content.js'],
              });
            } catch (err) {
              console.warn('Script injection after permission grant:', err);
            }
          }
        }
        sendResponse({ ok: granted });
      })();
    });
    return true;
  }

  (async () => {
    try {
      switch (message.type) {
        case 'GET_STORE_ENABLED': {
          const origin = String(message.origin || '');
          const enabled = await isOriginEnabled(origin);
          sendResponse({ ok: true, enabled });
          return;
        }

        case 'CHECK_PURCHASE': {
          const prefs = await getPreferences();
          const allowCloudFallback =
            typeof message.allowCloudFallback === 'boolean'
              ? message.allowCloudFallback
              : prefs.cloudFallbackOptIn;

          const parsed = await analyzeCheckoutWithFirebaseAI({
            rawPayload: message.payload ?? {},
            allowCloudFallback,
            forceMode: message.forceMode,
          });

          const summary =
            (await refreshBudgetSummaryFromFirestore().catch(() => null)) ??
            (await getCachedBudgetSummary());

          const effectiveAmountMinor =
            typeof message.manualAmountMinor === 'number'
              ? message.manualAmountMinor
              : parsed.amountMinor;

          const impact =
            effectiveAmountMinor !== null
              ? calculateBudgetImpact({
                  summary,
                  purchaseAmountMinor: effectiveAmountMinor,
                  purchaseCurrency: parsed.currency,
                  suggestedCategory: parsed.suggestedCategory,
                })
              : null;

          sendResponse({ ok: true, parsed, impact, summary });
          return;
        }

        case 'RECALCULATE_MANUAL_TOTAL': {
          const summary = await getCachedBudgetSummary();
          const amountMinor = Number(message.amountMinor);
          const currency = String(message.currency || 'GHS');
          const suggestedCategory = String(message.suggestedCategory || 'Shopping');

          const impact = calculateBudgetImpact({
            summary,
            purchaseAmountMinor: amountMinor,
            purchaseCurrency: currency,
            suggestedCategory,
          });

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
          const searchResult = await findCheaperOptionsWithSearch({
            productTitle: String(message.productTitle || ''),
            currency: String(message.currency || 'GHS'),
            currentAmountMinor: Math.max(
              0,
              Math.round(Number(message.amountMinor) || 0)
            ),
          });
          await chrome.storage.local.set({
            spendpause_last_search_result: searchResult,
          });
          if (sender.tab?.windowId !== undefined) {
            try {
              await chrome.sidePanel.open({ windowId: sender.tab.windowId });
            } catch {
              // Opening sidePanel may require direct user gesture; fallback still saves result
            }
          }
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
