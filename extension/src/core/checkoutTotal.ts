import { currencyCodePattern, normalizeCurrencyCode, parseCurrencyAmountToMinor } from './money';
import type { SanitizedCheckoutPayload } from './types';

const PAYABLE_LABEL = /\b(?:pay now|pay securely|authorize purchase|authorize payment|place (?:your )?order|confirm and pay|proceed to pay|order total|grand total|total to pay|amount due|due today|total)\b/i;
const NON_TOTAL = /\b(?:sub\s*total|shipping|delivery|tax|discount|estimated|before tax)\b/i;
const value = String.raw`\d[\d,]*(?:\.\d{1,2})?`;
const PRICE = new RegExp(
  String.raw`(?:GH[₵¢]|₵|CA\$|AU\$|A\$|R\$|US\$|[$€£₦₹]|KSh|\b(?:${currencyCodePattern}))\s*${value}|\b${value}\s+(?:${currencyCodePattern})\b`,
  'gi',
);

export function checkoutPriceTokens(text: string): string[] {
  return text.match(PRICE) ?? [];
}

export function resolveCheckoutTotal(
  evidence: SanitizedCheckoutPayload,
  fields: Record<string, unknown> | null,
): { amountMinor: number | null; currency: string; needsManualTotal: boolean } {
  const currency = typeof fields?.currency === 'string' && /^[A-Z]{3}$/i.test(fields.currency.trim())
    ? normalizeCurrencyCode(fields.currency)
    : evidence.currency;
  const amount = typeof fields?.amountMinor === 'number' && Number.isSafeInteger(fields.amountMinor) && fields.amountMinor > 0
    ? fields.amountMinor
    : null;
  if (fields?.isCheckout === false) {
    return { amountMinor: null, currency: evidence.currency, needsManualTotal: true };
  }

  if (evidence.totalMinor !== null) {
    return {
      amountMinor: evidence.totalMinor,
      currency: evidence.currency,
      needsManualTotal: amount !== evidence.totalMinor || currency !== evidence.currency,
    };
  }

  const payable = new Set<string>();
  for (const line of evidence.visibleSummaryText.split('\n')) {
    if (!PAYABLE_LABEL.test(line) || NON_TOTAL.test(line)) continue;
    const tokens = checkoutPriceTokens(line);
    if (tokens.length !== 1 || /\d\s*(?:-|–|—|\/|\bto\b)\s*(?:[A-Z$€£₵]*\s*)\d/i.test(line)) continue;
    const price = parseCurrencyAmountToMinor(tokens[0], evidence.currency);
    if (price) payable.add(`${price.currency}:${price.amountMinor}`);
  }
  const resolved = amount !== null && typeof fields?.confidence === 'number' &&
    fields.confidence >= 0.6 && payable.size === 1 && payable.has(`${currency}:${amount}`);
  return {
    amountMinor: resolved ? amount : null,
    currency: resolved ? currency : evidence.currency,
    needsManualTotal: !resolved,
  };
}
