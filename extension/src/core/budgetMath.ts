import { normalizeCurrencyCode } from './money';
import type {
  BudgetImpactProjection,
  BudgetSummarySync,
} from './types';

export const STALE_THRESHOLD_MS = 24 * 60 * 60 * 1000; // 24 hours

export function calculateBudgetImpact(params: {
  summary: BudgetSummarySync | null;
  purchaseAmountMinor: number;
  purchaseCurrency: string;
  suggestedCategory: string;
  nowMs?: number;
}): BudgetImpactProjection {
  const {
    summary,
    purchaseAmountMinor,
    purchaseCurrency,
    suggestedCategory,
    nowMs = Date.now(),
  } = params;

  const currency = normalizeCurrencyCode(purchaseCurrency);

  if (!summary) {
    return {
      currency,
      purchaseAmountMinor,
      hasBudgetSummary: false,
      sharingRevoked: false,
      isStale: false,
      staleReason: 'No budget summary paired yet. Sign in and enable sharing on your phone.',
      lastUpdatedAt: null,
      currencyMismatch: false,
      currentTrackedMinor: null,
      projectedAfterPurchaseMinor: null,
      projectedAfterBillsAndPurchaseMinor: null,
      matchedCategory: null,
    };
  }

  if (!summary.sharingEnabled) {
    return {
      currency,
      purchaseAmountMinor,
      hasBudgetSummary: false,
      sharingRevoked: true,
      isStale: true,
      staleReason: 'Budget summary sharing was turned off from your mobile app.',
      lastUpdatedAt: summary.updatedAt,
      currencyMismatch: false,
      currentTrackedMinor: null,
      projectedAfterPurchaseMinor: null,
      projectedAfterBillsAndPurchaseMinor: null,
      matchedCategory: null,
    };
  }

  const updatedMs = Date.parse(summary.updatedAt);
  const isStale =
    !Number.isFinite(updatedMs) || nowMs - updatedMs > STALE_THRESHOLD_MS;
  const staleReason = isStale
    ? 'Budget snapshot is older than 24 hours. Open SpendPause mobile to refresh.'
    : null;

  const summaryCurrency = normalizeCurrencyCode(summary.currency);
  const currencyMismatch = summaryCurrency !== currency;

  if (currencyMismatch) {
    return {
      currency,
      purchaseAmountMinor,
      hasBudgetSummary: true,
      sharingRevoked: false,
      isStale,
      staleReason: `Checkout uses ${currency}. Your budget uses ${summaryCurrency}.`,
      lastUpdatedAt: summary.updatedAt,
      currencyMismatch: true,
      currentTrackedMinor: summary.trackedBalanceMinor,
      projectedAfterPurchaseMinor: null,
      projectedAfterBillsAndPurchaseMinor: null,
      matchedCategory: null,
    };
  }

  const currentTrackedMinor = summary.trackedBalanceMinor;
  const projectedAfterPurchaseMinor =
    currentTrackedMinor !== null
      ? currentTrackedMinor - purchaseAmountMinor
      : null;

  const projectedAfterBillsAndPurchaseMinor =
    summary.projectedAfterBillsMinor !== null
      ? summary.projectedAfterBillsMinor - purchaseAmountMinor
      : projectedAfterPurchaseMinor !== null && summary.upcomingBillsTotalMinor > 0
        ? projectedAfterPurchaseMinor - summary.upcomingBillsTotalMinor
        : projectedAfterPurchaseMinor;

  const normalizedCategory = suggestedCategory.trim().toLowerCase();
  const matched = summary.categories.find(
    (c) => c.name.trim().toLowerCase() === normalizedCategory
  );

  const matchedCategory = matched
    ? (() => {
        const remainingBeforeMinor = matched.limitMinor - matched.spentMinor;
        const remainingAfterMinor = remainingBeforeMinor - purchaseAmountMinor;
        const overLimitByMinor =
          remainingAfterMinor < 0 ? Math.abs(remainingAfterMinor) : 0;
        return {
          name: matched.name,
          period: matched.period,
          limitMinor: matched.limitMinor,
          spentMinor: matched.spentMinor,
          remainingBeforeMinor,
          remainingAfterMinor,
          overLimitByMinor,
        };
      })()
    : null;

  return {
    currency,
    purchaseAmountMinor,
    hasBudgetSummary: true,
    sharingRevoked: false,
    isStale,
    staleReason,
    lastUpdatedAt: summary.updatedAt,
    currencyMismatch: false,
    currentTrackedMinor,
    projectedAfterPurchaseMinor,
    projectedAfterBillsAndPurchaseMinor,
    matchedCategory,
  };
}
