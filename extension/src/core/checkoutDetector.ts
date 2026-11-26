import { parseCurrencyAmountToMinor } from './money';
import { sanitizeCheckoutPayload } from './sanitizer';
import type { SanitizedCheckoutPayload } from './types';

export interface DetectedCheckout {
  isCheckout: boolean;
  fingerprint: string;
  payload: SanitizedCheckoutPayload;
  needsManualTotal: boolean;
  hasExplicitAnchor: boolean;
  anchorElement: HTMLElement | null;
}

const CHECKOUT_URL_RE =
  /(?:\/checkout|\/gp\/buy\/|order-summary|place-order|\/pay\b|cart\/review|checkouts\/)/i;
const PRODUCT_ONLY_URL_RE = /(?:\/product\/|\/dp\/|\/gp\/product\/|\/item\/|product\.html)/i;
const PAYMENT_CONTAINER_RE = /(?:card-number|credit-card|payment-form|cvv|cvc|cardholder)/i;

const PLACE_ORDER_RE =
  /\b(place\s+(?:your\s+)?order(?:\s+in\s+[a-z]{3})?|complete\s+(?:your\s+)?(?:purchase|order)|pay\s+now|confirm\s+(?:and\s+pay|order)|proceed\s+to\s+pay|buy\s+now\s+with)\b/i;

const CURRENCY_VALUE_RE = /(?:GH[₵¢]|GHS|\$|€|£)\s*\d[\d,]*(?:\.\d{1,2})?/i;

function isSafeSummaryContainer(el: HTMLElement): boolean {
  if (el.id === 'spendpause-checkout-card-host') return false;
  const classAndId = `${el.id} ${typeof el.className === 'string' ? el.className : ''}`;
  if (PAYMENT_CONTAINER_RE.test(classAndId)) return false;
  if (el.querySelector('input[autocomplete*="cc-"], input[name*="cardnumber" i]')) {
    return false;
  }
  return true;
}

function findOrderSummaryElement(doc: Document): {
  element: HTMLElement | null;
  explicit: boolean;
} {
  const explicitSample = doc.querySelector<HTMLElement>('[data-spendpause-checkout]');
  if (explicitSample && isSafeSummaryContainer(explicitSample)) {
    return { element: explicitSample, explicit: true };
  }

  const selectors = [
    '[data-checkout-summary]',
    '#subtotals-marketplace-table',
    '#spc-order-summary',
    '#checkout-order-summary',
    '#subtotals-marketplace-spp-bottom',
    '[data-testid="order-summary"]',
    '[aria-label*="Order Summary" i]',
    '.order-summary',
    '#order-summary',
    '.order-summary__sections',
    '.checkout-order-summary',
  ];
  for (const sel of selectors) {
    const el = doc.querySelector<HTMLElement>(sel);
    if (el && isSafeSummaryContainer(el)) {
      return { element: el, explicit: false };
    }
  }

  // Universal React/SPA fallback (Microsoft Store, Amazon /checkout/p/, Shopify, Stripe):
  // find a heading/label saying "Order summary" or "Order total:" and walk up to its summary card.
  const labels = Array.from(
    doc.querySelectorAll<HTMLElement>('h1, h2, h3, h4, strong, div, span, p, td, th')
  );
  for (const el of labels) {
    if (el.children.length > 2) continue;
    const text = el.textContent?.trim() ?? '';
    if (!/^(order\s+summary|order\s+total\s*:?)$/i.test(text)) continue;

    let parent: HTMLElement | null = el.parentElement;
    let depth = 0;
    while (parent && parent !== doc.body && depth < 6) {
      const boxText = parent.innerText || parent.textContent || '';
      if (
        CURRENCY_VALUE_RE.test(boxText) &&
        boxText.length >= 20 &&
        boxText.length <= 2800 &&
        isSafeSummaryContainer(parent)
      ) {
        return { element: parent, explicit: false };
      }
      parent = parent.parentElement;
      depth += 1;
    }
  }

  return { element: null, explicit: false };
}

function extractAmountFromRowLabel(
  root: HTMLElement,
  labelExactRe: RegExp,
  excludeRe?: RegExp
): string {
  const nodes = Array.from(
    root.querySelectorAll<HTMLElement>('div, span, p, td, th, dt, li, strong, b, label')
  );
  for (const node of nodes) {
    if (node.children.length > 2) continue;
    const labelText = node.textContent?.trim() ?? '';
    if (!labelText || labelText.length > 48) continue;
    if (excludeRe && excludeRe.test(labelText)) continue;
    if (!labelExactRe.test(labelText)) continue;

    if (CURRENCY_VALUE_RE.test(labelText)) {
      return labelText;
    }

    // Check next sibling or parent row (handles flex rows & table rows like <div>Total:</div><div>$548.74</div>)
    const row = node.parentElement;
    if (row) {
      const rowText = (row.innerText || row.textContent || '').replace(/\s+/g, ' ').trim();
      const match = rowText.match(CURRENCY_VALUE_RE);
      if (match && rowText.length < 160) {
        return `${labelText} ${match[0]}`;
      }
    }
  }
  return '';
}

function extractLabeledAmountFromText(
  text: string,
  labelPattern: RegExp,
  excludePattern?: RegExp
): string {
  const lines = text
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (excludePattern && excludePattern.test(line)) continue;
    if (labelPattern.test(line)) {
      if (CURRENCY_VALUE_RE.test(line)) {
        return line;
      }
      if (i + 1 < lines.length && CURRENCY_VALUE_RE.test(lines[i + 1])) {
        return `${line} ${lines[i + 1]}`;
      }
    }
  }
  return '';
}

export function detectCheckoutFromDocument(
  doc: Document,
  urlString: string
): DetectedCheckout | null {
  const urlLower = urlString.toLowerCase();

  const pageTypeAttr =
    doc.body?.getAttribute('data-page-type') ??
    doc.querySelector('[data-spendpause-page]')?.getAttribute('data-spendpause-page');

  if (pageTypeAttr === 'product' || pageTypeAttr === 'catalog') {
    return null;
  }

  const looksLikeProductUrl = PRODUCT_ONLY_URL_RE.test(urlLower);
  if (looksLikeProductUrl && pageTypeAttr !== 'checkout') {
    return null;
  }

  const { element: summaryCandidate, explicit: hasExplicitAnchor } =
    findOrderSummaryElement(doc);

  const hasPlaceOrderCta = Array.from(
    doc.querySelectorAll<HTMLElement>(
      'button, input[type="submit"], input[name*="placeYourOrder" i], a, [role="button"], #submitOrderButtonId'
    )
  ).some((el) => {
    const text =
      el.textContent?.trim() ||
      (el as HTMLInputElement).value ||
      el.getAttribute('aria-label') ||
      '';
    return PLACE_ORDER_RE.test(text);
  });

  const looksLikeCheckoutUrl = CHECKOUT_URL_RE.test(urlLower);

  const isGenuineCheckout =
    pageTypeAttr === 'checkout' ||
    Boolean(summaryCandidate && (hasPlaceOrderCta || looksLikeCheckoutUrl)) ||
    (looksLikeCheckoutUrl && hasPlaceOrderCta);

  if (!isGenuineCheckout) {
    return null;
  }

  const summaryRoot = summaryCandidate ?? doc.body;
  const parsedUrl = new URL(urlString);
  const hostName = parsedUrl.hostname.replace(/^www\./, '');
  const hostBrand = hostName.split('.')[0] ?? 'Store';
  const defaultBrand = hostBrand.charAt(0).toUpperCase() + hostBrand.slice(1);

  const merchantName =
    doc.querySelector('[data-merchant-name]')?.textContent?.trim() ??
    doc.querySelector('meta[property="og:site_name"]')?.getAttribute('content')?.trim() ??
    defaultBrand;

  const productEl =
    summaryRoot.querySelector(
      '[data-item-title], .order-item-title, .line-item-title, .asin-title, [data-testid="item-title"]'
    ) ??
    doc.querySelector(
      '[data-item-title], .order-item-title, .line-item-title, .asin-title, [data-testid="item-title"], .item-row .a-text-bold, .product__description__name'
    );
  const productTitle = productEl?.textContent?.trim() || `${merchantName} Checkout Order`;

  const summaryRawText = summaryRoot.innerText || summaryRoot.textContent || '';

  const subtotalText =
    summaryRoot.querySelector('[data-order-subtotal], .order-subtotal')?.textContent?.trim() ||
    extractAmountFromRowLabel(summaryRoot, /^(?:items?(?:\s*\(\d+\))?|subtotal)\s*:?$/i) ||
    extractLabeledAmountFromText(summaryRawText, /\b(items?(?:\s*\(\d+\))?|subtotal)\b/i);

  const shippingText =
    summaryRoot.querySelector('[data-order-shipping], .order-shipping')?.textContent?.trim() ||
    extractAmountFromRowLabel(summaryRoot, /^(?:shipping(?:\s*&\s*handling)?|delivery)\s*:?$/i) ||
    extractLabeledAmountFromText(summaryRawText, /\b(shipping|delivery|handling)\b/i);

  const taxText =
    extractAmountFromRowLabel(summaryRoot, /^(?:sales\s+tax|estimated\s+tax(?:\s+to\s+be\s+collected)?|vat|tax)\s*:?$/i) ||
    extractLabeledAmountFromText(summaryRawText, /\b(sales\s+tax|estimated\s+tax|vat|tax)\b/i);

  const discountText =
    summaryRoot.querySelector('[data-order-discount], .order-discount')?.textContent?.trim() ||
    extractLabeledAmountFromText(summaryRawText, /\b(discount|promo|coupon|savings)\b/i);

  const totalEl =
    summaryRoot.querySelector<HTMLElement>(
      '[data-order-total], .order-total, .grand-total, .grand-total-price, [data-testid="grand-total-price"], .payment-due__price'
    ) ??
    doc.querySelector<HTMLElement>(
      '[data-order-total], .order-total, .grand-total, .grand-total-price, [data-testid="grand-total-price"], .payment-due__price'
    );

  const totalText =
    totalEl?.textContent?.trim() ||
    extractAmountFromRowLabel(
      summaryRoot,
      /^(?:order\s+total|grand\s+total|total\s+to\s+pay|amount\s+due|estimated\s+total|total)\s*:?$/i,
      /\b(subtotal|before\s+tax)\b/i
    ) ||
    extractLabeledAmountFromText(
      summaryRawText,
      /\b(order\s+total|grand\s+total|total\s+to\s+pay|amount\s+due)\b/i,
      /\b(subtotal|before\s+tax)\b/i
    ) ||
    extractLabeledAmountFromText(
      summaryRawText,
      /^(?:estimated\s+)?total\s*:?/i,
      /\b(subtotal|before\s+tax)\b/i
    );

  const defaultCurrency = hostName.endsWith('.co.uk')
    ? 'GBP'
    : hostName.endsWith('.de') || hostName.endsWith('.fr') || hostName.endsWith('.es')
      ? 'EUR'
      : hostName.endsWith('.com')
        ? 'USD'
        : 'GHS';

  const subtotalParsed = parseCurrencyAmountToMinor(subtotalText, defaultCurrency);
  const shippingParsed = parseCurrencyAmountToMinor(shippingText, defaultCurrency);
  const discountParsed = parseCurrencyAmountToMinor(discountText, defaultCurrency);
  const totalParsed = parseCurrencyAmountToMinor(totalText, defaultCurrency);

  const currency =
    totalParsed?.currency ??
    subtotalParsed?.currency ??
    shippingParsed?.currency ??
    defaultCurrency;

  const summaryLines = [
    `Order Summary`,
    `${productTitle}`,
    subtotalText ? `Subtotal: ${subtotalText}` : '',
    shippingText ? `Shipping: ${shippingText}` : '',
    taxText ? `Tax: ${taxText}` : '',
    discountText ? `Discount: ${discountText}` : '',
    totalText ? `Order Total: ${totalText}` : '',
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

  const fingerprint = [
    parsedUrl.origin,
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
    hasExplicitAnchor,
    anchorElement: hasExplicitAnchor ? summaryCandidate : null,
  };
}
