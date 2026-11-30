export type InferenceSource =
  | 'ON_DEVICE'
  | 'IN_CLOUD'
  | 'MANUAL'
  | 'ONLINE_SEARCH';

export interface BudgetCategorySummary {
  id: string;
  name: string;
  period: 'weekly' | 'monthly';
  periodKey?: string;
  spentMinor: number;
  limitMinor: number;
}

export interface BudgetSummarySync {
  ownerUid: string;
  sharingEnabled: boolean;
  revision: number;
  currency: string;
  trackedBalanceMinor: number | null;
  upcomingBillsTotalMinor: number;
  projectedAfterBillsMinor: number | null;
  categories: BudgetCategorySummary[];
  updatedAt: string;
}

export interface PausedPurchaseItem {
  id: string;
  ownerUid: string;
  title: string;
  merchant: string;
  amountMinor: number;
  currency: string;
  category: string;
  status: 'waiting' | 'bought' | 'dismissed';
  sourceClient: 'mobile' | 'chrome';
  inferenceSource: InferenceSource;
  modelName: string | null;
  productUrl: string | null;
  createdAt: string;
  remindAt: string;
  updatedAt: string;
}

export interface SanitizedCheckoutPayload {
  merchantName: string;
  productTitle: string;
  currency: string;
  subtotalMinor: number | null;
  shippingMinor: number | null;
  discountMinor: number | null;
  totalMinor: number | null;
  visibleSummaryText: string;
}

export interface ParsedPurchaseCheck {
  cartSubtotal?: boolean;
  isCheckout?: boolean;
  productTitle: string;
  merchantName: string;
  amountMinor: number | null;
  currency: string;
  suggestedCategory: string;
  confidence: number;
  inferenceSource: InferenceSource;
  sourceLabel: string;
  modelName: string | null;
  needsManualTotal: boolean;
  fallbackReason?: string;
  errorMessage?: string;
}

export interface CheckoutLineItem {
  title: string;
  currency: string;
  amountMinor: number | null;
}

export interface BudgetImpactProjection {
  currency: string;
  purchaseAmountMinor: number;
  hasBudgetSummary: boolean;
  sharingRevoked: boolean;
  isStale: boolean;
  staleReason: string | null;
  lastUpdatedAt: string | null;
  currencyMismatch: boolean;
  conversionEstimated?: boolean;
  currentTrackedMinor: number | null;
  projectedAfterPurchaseMinor: number | null;
  projectedAfterBillsAndPurchaseMinor: number | null;
  matchedCategory: {
    name: string;
    period: 'weekly' | 'monthly';
    limitMinor: number;
    spentMinor: number;
    remainingBeforeMinor: number;
    remainingAfterMinor: number;
    overLimitByMinor: number;
  } | null;
}

export interface SearchSourceLink {
  title: string;
  uri: string;
}

export interface SearchCitation {
  text: string;
  source: SearchSourceLink;
}

export interface OnlineAlternativesResult {
  query: string;
  summaryText: string;
  sources: SearchSourceLink[];
  citations?: SearchCitation[];
  request?: { productTitle: string; currency: string; amountMinor: number | null };
  checkoutItems?: CheckoutLineItem[];
  searchSuggestionsHtml: string | null;
  inferenceSource: 'ONLINE_SEARCH';
  sourceLabel: 'Online search';
  modelName: string;
  errorMessage?: string;
}

export interface ExtensionPreferences {
  cloudFallbackOptIn: boolean;
  enabledOrigins: string[];
  disabledOrigins: string[];
}
