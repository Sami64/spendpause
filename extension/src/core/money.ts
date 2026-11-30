const CURRENCY_SYMBOLS: Record<string, string> = {
  GHS: 'GH₵\u00a0',
  USD: '$',
  EUR: '€',
  GBP: '£',
  NGN: '₦',
  KES: 'KSh ',
};

export const currencyCodePattern = [...Intl.supportedValuesOf('currency'), 'GHC'].join('|');
const printedCurrency = new RegExp(`\\b(${currencyCodePattern})(?=\\s*\\d)|\\d\\s+(${currencyCodePattern})\\b`, 'i');

export function normalizeCurrencyCode(currency: string): string {
  const code = currency.trim().toUpperCase();
  return code === 'GHC' ? 'GHS' : code;
}

export function formatMinorUnits(amountMinor: number, currency = 'GHS'): string {
  const code = normalizeCurrencyCode(currency);
  const symbol = CURRENCY_SYMBOLS[code] ?? `${code} `;
  const negative = amountMinor < 0;
  const absMinor = Math.abs(Math.round(amountMinor));
  const major = Math.floor(absMinor / 100);
  const minor = absMinor % 100;
  const formattedMajor = major.toLocaleString('en-US');
  const suffix = minor === 0 ? '' : `.${String(minor).padStart(2, '0')}`;
  return `${negative ? '-' : ''}${symbol}${formattedMajor}${suffix}`;
}

export function parseCurrencyAmountToMinor(
  rawText: string,
  fallbackCurrency = 'GHS'
): { amountMinor: number; currency: string } | null {
  const cleaned = rawText.trim();
  if (!cleaned) return null;

  let currency = normalizeCurrencyCode(fallbackCurrency);
  const printedCode = printedCurrency.exec(cleaned);
  const explicitCode = printedCode && normalizeCurrencyCode(printedCode[1] ?? printedCode[2]);
  if (explicitCode) {
    currency = explicitCode;
  } else if (/₵|GH¢|cedi/i.test(cleaned)) {
    currency = 'GHS';
  } else if (/CA\$/i.test(cleaned)) {
    currency = 'CAD';
  } else if (/AU?\$/i.test(cleaned)) {
    currency = 'AUD';
  } else if (/R\$/i.test(cleaned)) {
    currency = 'BRL';
  } else if (/\$/.test(cleaned)) {
    if (!['USD', 'CAD', 'AUD', 'NZD', 'SGD', 'HKD', 'MXN'].includes(currency)) currency = 'USD';
  } else if (/€/.test(cleaned)) {
    currency = 'EUR';
  } else if (/£/.test(cleaned)) {
    currency = 'GBP';
  } else if (/₦/.test(cleaned)) {
    currency = 'NGN';
  } else if (/KSh/i.test(cleaned)) {
    currency = 'KES';
  } else if (/₹/.test(cleaned)) {
    currency = 'INR';
  }

  // Reject explicit ranges like "GH₵120 - GH₵145" as ambiguous
  if (/\d[\d,.]*\s*[-–—to]+\s*(?:GH[₵¢]|₵|[A-Z]{3}|\$|€|£|₦|₹)?\s*\d/i.test(cleaned)) {
    return null;
  }

  const match = cleaned.match(/(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?/);
  if (!match) return null;

  const majorStr = match[1].replace(/,/g, '');
  const minorStr = (match[2] ?? '00').padEnd(2, '0');
  const major = Number.parseInt(majorStr, 10);
  const minor = Number.parseInt(minorStr, 10);
  if (!Number.isFinite(major) || !Number.isFinite(minor)) return null;

  return {
    amountMinor: major * 100 + minor,
    currency,
  };
}
