const CURRENCY_SYMBOLS: Record<string, string> = {
  GHS: 'GH₵\u00a0',
  USD: '$',
  EUR: '€',
  GBP: '£',
  NGN: '₦',
  KES: 'KSh ',
};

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
  if (/₵|GH¢|\bGH[SC](?![a-z])|cedi/i.test(cleaned)) {
    currency = 'GHS';
  } else if (/USD|\$/i.test(cleaned)) {
    currency = 'USD';
  } else if (/EUR|€/i.test(cleaned)) {
    currency = 'EUR';
  } else if (/GBP|£/i.test(cleaned)) {
    currency = 'GBP';
  }

  // Reject explicit ranges like "GH₵120 - GH₵145" as ambiguous
  if (/\d[\d,.]*\s*[-–—to]+\s*(?:GH[₵¢]|₵|GH[SC]|\$|€|£)?\s*\d/i.test(cleaned)) {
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
