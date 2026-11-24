import { parseCurrencyAmountToMinor } from './money';
import { sanitizeCheckoutPayload } from './sanitizer';
import type { SanitizedCheckoutPayload } from './types';

export interface DetectedCheckout {
  isCheckout: boolean;
  fingerprint: string;
  payload: SanitizedCheckoutPayload;
  needsManualTotal: boolean;
  anchorSelectorHint: string | null;
}

const CHECKOUT_URL_RE = /(?:checkout|order-summary|place-order|pay|cart\/review)/i;
const PRODUCT_ONLY_URL_RE = /(?:\/product\/|\/item\/|product\.html)/i;
const PAYMENT_CONTAINER_RE = /(?:card-number|credit-card|payment-form|cvv|cvc|cardholder)/i;

export function detectCheckoutFromDocument(
  doc: Document,
  urlString: string
): DetectedCheckout | null {
  const urlLower = urlString.toLowerCase();

  // Explicit opt-out or non-checkout product page signals
  const pageTypeAttr =
    doc.body?.getAttribute('data-page-type') ??
    doc.querySelector('[data-spendpause-page]')?.getAttribute('data-spendpause-page');

  if (pageTypeAttr === 'product' || pageTypeAttr === 'catalog') {
    return null;
  }

  const explicitCheckoutRoot =
    doc.querySelector<HTMLElement>('[data-spendpause-checkout]') ??
    doc.querySelector<HTMLElement>('[data-checkout-summary]') ??
    doc.querySelector<HTMLElement>('.order-summary, #order-summary, [aria-label*="Order Summary" i]');

  const hasPlaceOrderCta = Array.from(
    doc.querySelectorAll<HTMLElement>('button, input[type="submit"], a')
  ).some((el) =>
    /\b(place\s+order|complete\s+purchase|pay\s+now|confirm\s+order|proceed\s+to\s+pay)\b/i.test(
      el.textContent?.trim() ?? (el as HTMLInputElement).value ?? ''
    )
  );

  const looksLikeCheckoutUrl = CHECKOUT_URL_RE.test(urlLower);
  const looksLikeProductUrl = PRODUCT_ONLY_URL_RE.test(urlLower);

  const isGenuineCheckout =
    pageTypeAttr === 'checkout' ||
    Boolean(explicitCheckoutRoot && (hasPlaceOrderCta || looksLikeCheckoutUrl)) ||
    (looksLikeCheckoutUrl && !looksLikeProductUrl && hasPlaceOrderCta);

  if (!isGenuineCheckout) {
    return null;
  }

  const summaryRoot = explicitCheckoutRoot ?? doc.body;
  const merchantName =
    doc.querySelector('[data-merchant-name]')?.textContent?.trim() ??
    doc.querySelector('meta[property="og:site_name"]')?.getAttribute('content')?.trim() ??
    doc.title.split(/[|\-–—]/)[0]?.trim() ??
    'Online Store';

  const productEl =
    summaryRoot.querySelector('[data-item-title], .order-item-title, .line-item-title') ??
    doc.querySelector('[data-item-title], .order-item-title, h2, h1');
  const productTitle = productEl?.textContent?.trim() || 'Checkout Order';

  const subtotalText =
    summaryRoot.querySelector('[data-order-subtotal], .order-subtotal')?.textContent ?? '';
  const shippingText =
    summaryRoot.querySelector('[data-order-shipping], .order-shipping')?.textContent ?? '';
  const discountText =
    summaryRoot.querySelector('[data-order-discount], .order-discount')?.textContent ?? '';
  const totalEl =
    summaryRoot.querySelector<HTMLElement>('[data-order-total], .order-total, .grand-total') ??
    doc.querySelector<HTMLElement>('[data-order-total], .order-total, .grand-total');
  const totalText = totalEl?.textContent?.trim() ?? '';

  const subtotalParsed = parseCurrencyAmountToMinor(subtotalText);
  const shippingParsed = parseCurrencyAmountToMinor(shippingText);
  const discountParsed = parseCurrencyAmountToMinor(discountText);
  const totalParsed = parseCurrencyAmountToMinor(totalText);

  const currency =
    totalParsed?.currency ??
    subtotalParsed?.currency ??
    shippingParsed?.currency ??
    'GHS';

  const summaryLines = [
    `Order Summary`,
    `${productTitle}`,
    subtotalText ? `Subtotal: ${subtotalText.trim()}` : '',
    shippingText ? `Shipping: ${shippingText.trim()}` : '',
    discountText ? `Discount: ${discountText.trim()}` : '',
    totalText ? `Order Total: ${totalText.trim()}` : '',
  ]
    .filter(Boolean)
    .join('\n');

  const payload = sanitizeCheckoutPayload({
    merchantName,
    productTitle,
    currency,
    subtotalMinor: subtotalParsed?.amountMinor ?? null,
    shippingMinor: shippingParsed?.amountMinor ?? null,
    discountMinor: discountParsed?.amountMinor ?? null,
    totalMinor: totalParsed?.amountMinor ?? null,
    visibleSummaryText: summaryLines,
  });

  // Never anchor inside payment input fields
  let anchorSelectorHint: string | null = null;
  if (summaryRoot && summaryRoot !== doc.body) {
    const classAndId = `${summaryRoot.id} ${summaryRoot.className}`;
    if (!PAYMENT_CONTAINER_RE.test(classAndId)) {
      anchorSelectorHint = summaryRoot.id
        ? `#${summaryRoot.id}`
        : '[data-spendpause-checkout], [data-checkout-summary], .order-summary';
    }
  }

  const fingerprint = [
    new URL(urlString).origin,
    payload.merchantName,
    payload.productTitle,
    payload.currency,
    payload.subtotalMinor ?? 'na',
    payload.shippingMinor ?? 'na',
    payload.discountMinor ?? 'na',
    payload.totalMinor ?? 'ambiguous',
  ].join('|');

  return {
    isCheckout: true,
    fingerprint,
    payload,
    needsManualTotal: payload.totalMinor === null,
    anchorSelectorHint,
  };
}
