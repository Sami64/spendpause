import { checkoutPriceTokens } from './checkoutTotal';
import { formatMinorUnits, parseCurrencyAmountToMinor } from './money';
import { sanitizeCheckoutItems, sanitizeCheckoutPayload } from './sanitizer';
import type { CheckoutLineItem, SanitizedCheckoutPayload } from './types';

export interface DetectedCheckout {
  isCheckout: boolean;
  cartSubtotal?: boolean;
  fingerprint: string;
  payload: SanitizedCheckoutPayload;
  items: CheckoutLineItem[];
  needsManualTotal: boolean;
  hasExplicitAnchor: boolean;
  anchorElement: HTMLElement | null;
}

const CHECKOUT_URL_RE =
  /(?:\/checkout|\/gp\/buy\/|order-summary|place-order|\/pay\b|cart\/review|checkouts\/)/i;
const PRODUCT_ONLY_URL_RE = /(?:\/product\/|\/dp\/|\/gp\/product\/|\/item\/|product\.html)/i;
const PAYMENT_CONTAINER_RE = /(?:card-number|credit-card|payment-form|cvv|cvc|cardholder)/i;

const PLACE_ORDER_RE =
  /\b(place\s+(?:your\s+)?order(?:\s+in\s+[a-z]{3})?|complete\s+(?:your\s+)?(?:purchase|order)|pay\s+(?:now|securely)|authorize\s+(?:purchase|payment)|confirm\s+(?:and\s+pay|order)|proceed\s+to\s+pay|buy\s+now\s+with)\b/i;

const CURRENCY_VALUE_RE = /(?:GH[₵¢]|₵|GH[SC]|\$|€|£)\s*\d[\d,]*(?:\.\d{1,2})?/i;

function isElementVisible(el: HTMLElement): boolean {
  if (typeof el.getClientRects === 'function') {
    if (el.getClientRects().length === 0) return false;
  }
  if (typeof window !== 'undefined' && typeof window.getComputedStyle === 'function') {
    const style = window.getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden') return false;
  }
  return true;
}

function isSafeSummaryContainer(el: HTMLElement): boolean {
  if (el.id === 'spendpause-checkout-card-host') return false;
  const classAndId = `${el.id} ${typeof el.className === 'string' ? el.className : ''}`;
  if (PAYMENT_CONTAINER_RE.test(classAndId)) return false;
  if (el.querySelector('input[autocomplete*="cc-"], input[name*="cardnumber" i]')) {
    return false;
  }
  return true;
}

function hasCurrencyText(el: HTMLElement): boolean {
  const txt = el.innerText || el.textContent || '';
  return CURRENCY_VALUE_RE.test(txt);
}

function findCheckoutItems(doc: Document, summary: HTMLElement, host: string, currency: string): CheckoutLineItem[] {
  const isJumia = host === 'jumia.com.gh';
  const isOraimo = host === 'gh.oraimo.com';
  const rows = isJumia
    ? doc.querySelectorAll<HTMLElement>('.crs-w._shp .crs > .itm')
    : isOraimo
      ? doc.querySelectorAll<HTMLElement>('.overview-products > .checkout-product')
      : summary.querySelectorAll<HTMLElement>('[data-checkout-item], [data-order-item], .order-item, .line-item');
  const titleSelector = isJumia ? 'p.-elli2'
    : isOraimo ? '.product-title' : '[data-item-title], .order-item-title, .line-item-title';
  const priceSelector = isJumia ? 'p.-ptxs.-gy5'
    : isOraimo ? '.product-price' : '[data-item-price], .order-item-price, .line-item-price';
  const items = sanitizeCheckoutItems(Array.from(rows).filter(isElementVisible).map((row) => {
    const label = row.querySelector<HTMLElement>(titleSelector);
    const price = row.querySelector<HTMLElement>(priceSelector);
    const image = isJumia ? row.querySelector<HTMLImageElement>('img[alt]') : null;
    const title = (label && isElementVisible(label) && label.textContent?.trim()) || image?.alt || '';
    const amount = price ? parseCurrencyAmountToMinor(price.textContent ?? '', currency) : null;
    return { title, currency: amount?.currency ?? currency, amountMinor: amount?.amountMinor ?? null };
  }));
  if (items.length) return items;
  // Checkouts can render line items in a separate region from the order total.
  const isItemsHeading = /^(?:items in your order|order items|items in your cart)\b/i;
  const heading = Array.from(doc.querySelectorAll<HTMLElement>('h1, h2, h3, h4, [role="heading"], strong, span, div'))
    .find((el) => (el.textContent?.trim().length ?? 0) <= 65 &&
      isItemsHeading.test(el.textContent?.trim() ?? '') && isElementVisible(el));
  const productPath = /\/(?:games\/store|products?|product-detail|p|item|dp)\/[^/?#]+/i;
  const utilityTitle = /^(?:edit|view|change|remove)\s|^(?:learn more|checkout|cart)$/i;
  const links = Array.from(doc.querySelectorAll<HTMLAnchorElement>('a[href]'));
  const scope = heading?.parentElement?.parentElement?.parentElement?.parentElement;
  const candidates = new Map<string, CheckoutLineItem>();

  for (const link of links) {
    const title = (link.innerText || link.textContent || '').trim();
    const path = URL.parse(link.href, doc.URL)?.pathname ?? '';
    const isProductLink = productPath.test(path);
    const inItemsSection = Boolean(heading && scope?.contains(link) &&
      (heading.compareDocumentPosition(link) & Node.DOCUMENT_POSITION_FOLLOWING));
    if (!title || title.length > 160 || !isElementVisible(link) ||
        utilityTitle.test(title) || (!isProductLink && !inItemsSection)) continue;
    if (link.closest('header, footer, nav, [role="navigation"], address')) continue;

    let item: CheckoutLineItem | null = null;
    for (let row = link.parentElement, depth = 0; row && depth < 6;
      row = row.parentElement, depth++) {
      if (!isSafeSummaryContainer(row) || row === doc.body) break;
      const text = row.innerText || row.textContent || '';
      if (text.length > 1100 || /\b(?:order total|order summary|payment method|billing address)\b/i.test(text)) break;
      const otherProduct = Array.from(row.querySelectorAll<HTMLAnchorElement>('a[href]'))
        .some((other) => other !== link && productPath.test(URL.parse(other.href, doc.URL)?.pathname ?? '') &&
          other.href !== link.href && Boolean(other.textContent?.trim()));
      if (otherProduct) break;
      const prices = checkoutPriceTokens(text);
      const price = parseCurrencyAmountToMinor(prices.at(-1) ?? '', currency);
      if (!price) continue;
      item = { title, currency: price.currency, amountMinor: price.amountMinor };
      break;
    }
    if (item || (isProductLink && inItemsSection)) {
      candidates.set(title, item ?? { title, currency, amountMinor: null });
    }
  }
  return sanitizeCheckoutItems([...candidates.values()]);

}

function findOrderSummaryElement(doc: Document, isOraimo: boolean): {
  element: HTMLElement | null;
  explicit: boolean;
} {
  const explicitSample = doc.querySelector<HTMLElement>('[data-spendpause-checkout]');
  if (explicitSample && isSafeSummaryContainer(explicitSample)) {
    return { element: explicitSample, explicit: true };
  }

  const selectors = [
    ...(isOraimo ? ['.checkout-summary'] : []),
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
    const candidates = Array.from(doc.querySelectorAll<HTMLElement>(sel));
    for (const el of candidates) {
      if (isSafeSummaryContainer(el) && isElementVisible(el) && hasCurrencyText(el)) {
        return { element: el, explicit: false };
      }
    }
  }

  // Universal React/SPA fallback (Microsoft Store, Amazon /checkout/p/, Shopify, Stripe):
  // find a visible heading/label saying "Order summary" or "Order total:" and walk up to its summary card.
  const labels = Array.from(
    doc.querySelectorAll<HTMLElement>('h1, h2, h3, h4, strong, div, span, p, td, th')
  );
  for (const el of labels) {
    if (el.children.length > 2) continue;
    if (!isElementVisible(el)) continue;
    const text = el.textContent?.trim() ?? '';
    if (!/^(order\s+summary|order\s+total(?:\s*:.*)?)$/i.test(text)) continue;

    let parent: HTMLElement | null = el;
    let depth = 0;
    while (parent && parent !== doc.body && depth < 6) {
      const boxText = parent.innerText || parent.textContent || '';
      if (
        CURRENCY_VALUE_RE.test(boxText) &&
        boxText.length >= 12 &&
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

function readOraimoTotal(summary: HTMLElement): string {
  const labels = summary.querySelectorAll<HTMLElement>(':scope > .summary-item > .summary-key');
  const totalLabel = Array.from(labels).find((label) =>
    /^total$/i.test(label.textContent?.trim() ?? '') && isElementVisible(label)
  );
  const value = totalLabel?.parentElement?.querySelector<HTMLElement>(':scope > .summary-val');
  if (!value || !isElementVisible(value)) return '';

  // Oraimo renders the payable amount as direct text and savings in a nested span.
  return Array.from(value.childNodes)
    .filter((node) => node.nodeType === Node.TEXT_NODE)
    .map((node) => node.textContent)
    .join('')
    .trim();
}

function extractAmountFromRowLabel(
  root: HTMLElement,
  labelStartRe: RegExp,
  excludeRe?: RegExp
): string {
  const nodes = Array.from(
    root.querySelectorAll<HTMLElement>('div, span, p, td, th, dt, li, strong, b, label, h1, h2, h3, h4')
  );
  for (const node of nodes) {
    if (node.children.length > 3) continue;
    if (!isElementVisible(node)) continue;
    const labelText = (node.innerText || node.textContent || '').replace(/\s+/g, ' ').trim();
    if (!labelText || labelText.length > 90) continue;
    if (excludeRe && excludeRe.test(labelText)) continue;
    if (!labelStartRe.test(labelText)) continue;

    // Inline match like "Order total: GHS 673.61"
    if (CURRENCY_VALUE_RE.test(labelText)) {
      return labelText;
    }

    // Sibling / parent row match like <div>Total:</div><div>$548.74</div>
    const row = node.parentElement;
    if (row) {
      const rowText = (row.innerText || row.textContent || '').replace(/\s+/g, ' ').trim();
      if (excludeRe && excludeRe.test(rowText)) continue;
      const match = rowText.match(CURRENCY_VALUE_RE);
      if (match && rowText.length < 180) {
        return `${labelText} ${match[0]}`;
      }
    }
  }
  return '';
}

export function extractLabeledAmountFromText(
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

const STRONG_PAYMENT_CUE =
  /^(?:pay now|pay securely|authorize purchase|authorize payment|place (?:your )?order|confirm and pay|proceed to pay|order total|grand total|total to pay|amount due|due today):/i;

// Arbitrary pages can contain private data. Collect monetary evidence and
// checkout labels rather than forwarding the page text or form contents.
function collectVisiblePriceEvidence(doc: Document): string[] {
  const payable = new Set<string>();
  const otherPrices = new Set<string>();
  const walker = doc.createTreeWalker(doc.body, 4);
  const safeContext = /\b(pay now|pay securely|authorize purchase|authorize payment|place (?:your )?order|confirm and pay|proceed to pay|order total|grand total|total to pay|amount due|due today|subtotal|shipping|delivery|tax|discount|total)\b/i;
  for (let node = walker.nextNode(), count = 0; node && count < 2500 && payable.size < 8; node = walker.nextNode(), count++) {
    const element = node.parentElement;
    const text = node.textContent?.trim() ?? '';
    const prices = text.length <= 200 ? checkoutPriceTokens(text) : [];
    if (!prices.length || !element || !isElementVisible(element)) continue;
    if (element.closest('script, style, textarea, select, [contenteditable], address, [hidden], [aria-hidden="true"], #spendpause-checkout-card-host')) continue;
    const context = text.match(safeContext)?.[0]
      ?? element.closest('button, [role="button"]')?.textContent?.match(safeContext)?.[0]
      ?? element.previousElementSibling?.textContent?.trim().match(safeContext)?.[0]
      ?? element.parentElement?.previousElementSibling?.textContent?.trim().match(safeContext)?.[0];
    const line = context ? `${context}: ${prices.join(' / ')}` : prices.join(' / ');
    if (STRONG_PAYMENT_CUE.test(line)) payable.add(line);
    else if (otherPrices.size < 8) otherPrices.add(line);
  }
  return [...payable, ...otherPrices];
}

export function detectCheckoutFromDocument(
  doc: Document,
  urlString: string,
  manual = false,
): DetectedCheckout | null {
  if (!doc.body) return null;
  let parsedUrl: URL;
  try {
    parsedUrl = new URL(urlString);
  } catch {
    return null;
  }

  const urlLower = urlString.toLowerCase();
  const hostName = parsedUrl.hostname.replace(/^www\./, '');
  const isOraimo = hostName === 'gh.oraimo.com';

  const pageTypeAttr =
    doc.body?.getAttribute('data-page-type') ??
    doc.querySelector('[data-spendpause-page]')?.getAttribute('data-spendpause-page');

  if (!manual && (pageTypeAttr === 'product' || pageTypeAttr === 'catalog')) {
    return null;
  }

  const looksLikeProductUrl = PRODUCT_ONLY_URL_RE.test(urlLower);
  const { element: summaryCandidate, explicit: hasExplicitAnchor } =
    findOrderSummaryElement(doc, isOraimo);

  const hasPlaceOrderCta = Array.from(
    doc.querySelectorAll<HTMLElement>(
      'button, input[type="submit"], input[name*="placeYourOrder" i], a, [role="button"], #submitOrderButtonId'
    )
  ).some((el) => {
    if (!isElementVisible(el)) return false;
    const text =
      el.textContent?.trim() ||
      (el as HTMLInputElement).value ||
      el.getAttribute('aria-label') ||
      '';
    return PLACE_ORDER_RE.test(text);
  });

  const looksLikeCheckoutUrl = CHECKOUT_URL_RE.test(urlLower);

  if (!manual && looksLikeProductUrl && pageTypeAttr !== 'checkout' && !hasPlaceOrderCta) {
    return null;
  }

  const isGenuineCheckout =
    pageTypeAttr === 'checkout' ||
    Boolean(summaryCandidate && (hasPlaceOrderCta || looksLikeCheckoutUrl)) ||
    (looksLikeCheckoutUrl && hasPlaceOrderCta);
  const isCart = !isGenuineCheckout && /\/cart\/?$/i.test(parsedUrl.pathname);
  const visiblePrices = isGenuineCheckout ? [] : collectVisiblePriceEvidence(doc);

  const hasCheckoutEvidence = visiblePrices.some((line) => STRONG_PAYMENT_CUE.test(line))
    || (visiblePrices.length > 0 && (hasPlaceOrderCta || looksLikeCheckoutUrl));
  if (!manual && !isGenuineCheckout && !isCart && !hasCheckoutEvidence) {
    return null;
  }

  const summaryRoot = summaryCandidate ?? doc.body;
  const hostBrand = hostName.split('.')[0] ?? 'Store';
  const defaultBrand = isOraimo ? 'Oraimo' : hostBrand.charAt(0).toUpperCase() + hostBrand.slice(1);

  const merchantName =
    doc.querySelector('[data-merchant-name]')?.textContent?.trim() ??
    doc.querySelector('meta[property="og:site_name"]')?.getAttribute('content')?.trim() ??
    defaultBrand;

  const productEl =
    summaryRoot.querySelector(
      '[data-item-title], .order-item-title, .line-item-title, .asin-title, [data-testid="item-title"]'
    ) ??
    doc.querySelector(
      '[data-item-title], .order-item-title, .line-item-title, .asin-title, [data-testid="item-title"], .item-row .a-text-bold, [data-csa-c-slot-id*="item"] .a-text-bold, .product__description__name'
    );

  const summaryRawText = summaryRoot.innerText || summaryRoot.textContent || '';
  const bodyRawText = doc.body ? doc.body.innerText || doc.body.textContent || '' : '';

  const subtotalText =
    summaryRoot.querySelector('[data-order-subtotal], .order-subtotal')?.textContent?.trim() ||
    extractAmountFromRowLabel(summaryRoot, /^(?:items?(?:\s*\(\d+\))?|subtotal)\b/i) ||
    extractLabeledAmountFromText(summaryRawText, /\b(items?(?:\s*\(\d+\))?|subtotal)\b/i) ||
    extractLabeledAmountFromText(bodyRawText, /\b(items?(?:\s*\(\d+\))?|subtotal)\b/i);

  const shippingText =
    summaryRoot.querySelector('[data-order-shipping], .order-shipping')?.textContent?.trim() ||
    extractAmountFromRowLabel(summaryRoot, /^(?:shipping(?:\s*&\s*handling)?|delivery)\b/i) ||
    extractLabeledAmountFromText(summaryRawText, /\b(shipping|delivery|handling)\b/i);

  const taxText =
    extractAmountFromRowLabel(summaryRoot, /^(?:sales\s+tax|estimated\s+tax(?:\s+to\s+be\s+collected)?|vat|tax)\b/i) ||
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

  const oraimoTotal = isOraimo && summaryRoot.matches('.checkout-summary')
    ? readOraimoTotal(summaryRoot)
    : null;
  const totalText = oraimoTotal ?? (
    (totalEl && isElementVisible(totalEl) ? totalEl.textContent?.trim() : '') ||
    extractAmountFromRowLabel(
      summaryRoot,
      /^(?:order\s+total|grand\s+total|total\s+to\s+pay|amount\s+due|estimated\s+total|total)\b/i,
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
    ) ||
    // Whole-page visible fallback (catches Amazon responsive bottom "Order total: GHS 673.61" bar)
    extractAmountFromRowLabel(
      doc.body,
      /^(?:order\s+total|grand\s+total|total\s+to\s+pay|amount\s+due)\b/i,
      /\b(subtotal|before\s+tax)\b/i
    ) ||
    extractLabeledAmountFromText(
      bodyRawText,
      /\b(order\s+total|grand\s+total|total\s+to\s+pay|amount\s+due)\b/i,
      /\b(subtotal|before\s+tax)\b/i
    ) ||
    extractLabeledAmountFromText(
      bodyRawText,
      /^(?:estimated\s+)?total\s*:?/i,
      /\b(subtotal|before\s+tax)\b/i
    ));

  const defaultCurrency = hostName.endsWith('.co.uk')
    ? 'GBP'
    : hostName.endsWith('.de') || hostName.endsWith('.fr') || hostName.endsWith('.es')
      ? 'EUR'
      : hostName.endsWith('.com') && !isOraimo
        ? 'USD'
        : 'GHS';

  const subtotalPrices = checkoutPriceTokens(subtotalText);
  const subtotalParsed = subtotalPrices.length === 1
    ? parseCurrencyAmountToMinor(subtotalPrices[0], defaultCurrency)
    : isCart ? null : parseCurrencyAmountToMinor(subtotalText, defaultCurrency);
  const shippingParsed = parseCurrencyAmountToMinor(shippingText, defaultCurrency);
  const discountParsed = parseCurrencyAmountToMinor(discountText, defaultCurrency);
  if (isCart && (!subtotalParsed || subtotalParsed.amountMinor <= 0)) return null;
  const totalParsed = isGenuineCheckout ? parseCurrencyAmountToMinor(totalText, defaultCurrency) : null;

  const currency =
    totalParsed?.currency ??
    subtotalParsed?.currency ??
    shippingParsed?.currency ??
    defaultCurrency;

  const items = findCheckoutItems(doc, summaryRoot, hostName, currency);
  const productTitle = items.length > 1 ? `${merchantName} Checkout Order`
    : items[0]?.title || productEl?.textContent?.trim() || `${merchantName} Checkout Order`;

  const summaryLines = [
    isGenuineCheckout ? 'Order Summary' : 'Visible price evidence',
    ...(isGenuineCheckout || isCart ? [productTitle] : []),
    ...items.map((item) => `Item: ${item.title}${item.amountMinor === null ? '' : ` · ${formatMinorUnits(item.amountMinor, item.currency)}`}`),
    (isGenuineCheckout || isCart) && subtotalText ? `Subtotal: ${subtotalText}` : '',
    isGenuineCheckout && shippingText ? `Shipping: ${shippingText}` : '',
    isGenuineCheckout && taxText ? `Tax: ${taxText}` : '',
    isGenuineCheckout && discountText ? `Discount: ${discountText}` : '',
    totalParsed ? `Order Total: ${totalText}` : '',
    ...(totalParsed ? [] : (visiblePrices.length ? visiblePrices : collectVisiblePriceEvidence(doc))),
  ]
    .filter(Boolean)
    .join('\n');

  const payload = sanitizeCheckoutPayload({
    merchantName,
    productTitle: isGenuineCheckout || isCart ? productTitle : `${defaultBrand} Checkout Order`,
    currency,
    subtotalMinor: isGenuineCheckout || isCart ? subtotalParsed?.amountMinor ?? null : null,
    shippingMinor: isGenuineCheckout ? shippingParsed?.amountMinor ?? null : null,
    discountMinor: isGenuineCheckout ? discountParsed?.amountMinor ?? null : null,
    totalMinor: totalParsed?.amountMinor ?? null,
    visibleSummaryText: summaryLines,
  });

  const fingerprint = [
    parsedUrl.origin,
    parsedUrl.pathname,
    payload.merchantName,
    payload.productTitle,
    payload.currency,
    payload.subtotalMinor ?? 'na',
    payload.shippingMinor ?? 'na',
    payload.discountMinor ?? 'na',
    payload.totalMinor ?? 'ambiguous',
    payload.visibleSummaryText,
    JSON.stringify(items),
  ].join('|');

  return {
    isCheckout: true,
    fingerprint,
    payload,
    cartSubtotal: isCart,
    items: isGenuineCheckout || isCart ? items : [],
    needsManualTotal: payload.totalMinor === null,
    hasExplicitAnchor,
    anchorElement: hasExplicitAnchor ? summaryCandidate : null,
  };
}
