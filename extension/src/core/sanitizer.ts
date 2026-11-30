import { normalizeCurrencyCode } from './money';
import type { CheckoutLineItem, SanitizedCheckoutPayload } from './types';

const EMAIL_RE = /\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/gi;
const PHONE_RE = /(?:\+?\d[\d\s\-()]{7,}\d)(?!\d|[ \t]*(?:mAh|Wh)\b)/gi;
const CARD_RE = /\b(?:\d[ -]*?){13,19}\b/g;
const SENSITIVE_LINE_RE =
  /(?:account\s*(?:no|number|balance)|tracked\s*balance|card\s*number|cvv|cvc|expiry|billing\s*address|shipping\s*address|momo\s*number|iban|routing)/i;

function redactSensitiveText(input: string, maxLen: number): string {
  const lines = input
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line.length > 0 && !SENSITIVE_LINE_RE.test(line));

  const joined = lines
    .join('\n')
    .replace(EMAIL_RE, '[redacted]')
    .replace(CARD_RE, '[redacted]')
    .replace(PHONE_RE, '[redacted]')
    .replace(/\s{2,}/g, ' ')
    .trim();

  return joined.slice(0, maxLen);
}

function sanitizeOptionalMinor(value: unknown): number | null {
  if (typeof value !== 'number' || !Number.isFinite(value)) return null;
  const rounded = Math.round(value);
  return rounded >= 0 ? rounded : null;
}

export function sanitizeCheckoutItems(value: unknown): CheckoutLineItem[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((item) => {
    if (typeof item?.title !== 'string' || typeof item.currency !== 'string' || !/^[a-z]{3}$/i.test(item.currency.trim())) return [];
    const title = redactSensitiveText(item.title, 160);
    if (!title) return [];
    return [{ title, currency: normalizeCurrencyCode(item.currency), amountMinor: sanitizeOptionalMinor(item.amountMinor) }];
  });
}

/**
 * Strictly applies the SpendPause cloud-eligible allowlist.
 * Only product/merchant/price summary fields pass through.
 * Account balances, ledger history, card numbers, emails, phone numbers,
 * and billing/shipping addresses are stripped before any AI invocation.
 */
export function sanitizeCheckoutPayload(
  raw: Record<string, unknown>
): SanitizedCheckoutPayload {
  const rawCurrency =
    typeof raw.currency === 'string' && /^[A-Z]{3}$/i.test(raw.currency.trim())
      ? normalizeCurrencyCode(raw.currency)
      : 'GHS';

  const merchantName = redactSensitiveText(
    typeof raw.merchantName === 'string' ? raw.merchantName : 'Online Store',
    80
  ) || 'Online Store';

  const productTitle = redactSensitiveText(
    typeof raw.productTitle === 'string' ? raw.productTitle : 'Checkout Order',
    160
  ) || 'Checkout Order';

  const visibleSummaryText = redactSensitiveText(
    typeof raw.visibleSummaryText === 'string' ? raw.visibleSummaryText : '',
    400
  );

  return {
    merchantName,
    productTitle,
    currency: rawCurrency,
    subtotalMinor: sanitizeOptionalMinor(raw.subtotalMinor),
    shippingMinor: sanitizeOptionalMinor(raw.shippingMinor),
    discountMinor: sanitizeOptionalMinor(raw.discountMinor),
    totalMinor: sanitizeOptionalMinor(raw.totalMinor),
    visibleSummaryText,
  };
}
