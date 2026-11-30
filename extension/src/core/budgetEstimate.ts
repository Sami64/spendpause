import { calculateBudgetImpact } from './budgetMath';
import { normalizeCurrencyCode } from './money';
import type { BudgetImpactProjection } from './types';

const rateCache = new Map<string, { rate: number; expires: number }>();

async function referenceRate(from: string, to: string): Promise<number | null> {
  const code = /^[A-Z]{3}$/;
  if (!code.test(from) || !code.test(to)) return null;
  const key = `${from}/${to}`;
  const cached = rateCache.get(key);
  if (cached && Date.now() < cached.expires) return cached.rate;
  try {
    const response = await fetch(`https://api.frankfurter.dev/v2/rate/${key}`, {
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) return null;
    const data = await response.json();
    if (data.base !== from || data.quote !== to ||
        typeof data.rate !== 'number' || !Number.isFinite(data.rate) || data.rate <= 0) return null;
    rateCache.set(key, { rate: data.rate, expires: Date.now() + 12 * 60 * 60 * 1000 });
    return data.rate;
  } catch {
    return null;
  }
}

export async function estimateCheckoutImpact(
  params: Parameters<typeof calculateBudgetImpact>[0],
  getRate = referenceRate,
): Promise<BudgetImpactProjection> {
  const original = calculateBudgetImpact(params);
  if (!original.currencyMismatch || !params.summary) return original;
  const targetCurrency = normalizeCurrencyCode(params.summary.currency);
  const rate = await getRate(original.currency, targetCurrency);
  if (rate === null) return original;
  const amount = Math.round(params.purchaseAmountMinor * rate);
  if (!Number.isSafeInteger(amount) || amount <= 0) return original;
  return {
    ...calculateBudgetImpact({ ...params, purchaseCurrency: targetCurrency, purchaseAmountMinor: amount }),
    conversionEstimated: true,
  };
}
