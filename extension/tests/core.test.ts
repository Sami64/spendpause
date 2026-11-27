import { describe, it, expect } from 'vitest';
import { formatMinorUnits, parseCurrencyAmountToMinor } from '../src/core/money';
import { sanitizeCheckoutPayload } from '../src/core/sanitizer';
import { calculateBudgetImpact } from '../src/core/budgetMath';
import { extractLabeledAmountFromText } from '../src/core/checkoutDetector';
import type { BudgetSummarySync } from '../src/core/types';

describe('Money minor units & formatting', () => {
  it('formats GHS amounts cleanly without trailing .00', () => {
    expect(formatMinorUnits(70000, 'GHS')).toBe('GH₵700');
    expect(formatMinorUnits(62000, 'GHS')).toBe('GH₵620');
    expect(formatMinorUnits(52000, 'GHS')).toBe('GH₵520');
    expect(formatMinorUnits(10050, 'GHS')).toBe('GH₵100.50');
    expect(formatMinorUnits(-3000, 'GHS')).toBe('-GH₵30');
  });

  it('parses valid currency totals and rejects ambiguous ranges', () => {
    expect(parseCurrencyAmountToMinor('GH₵100.00')).toEqual({
      amountMinor: 10000,
      currency: 'GHS',
    });
    expect(parseCurrencyAmountToMinor('GHS 80')).toEqual({
      amountMinor: 8000,
      currency: 'GHS',
    });
    expect(
      parseCurrencyAmountToMinor('Estimated GH₵120 - GH₵145 (calculated later)')
    ).toBeNull();
  });
});

describe('Cloud-eligible payload sanitizer allowlist', () => {
  it('strips balances, account details, emails, phone numbers, and card digits', () => {
    const clean = sanitizeCheckoutPayload({
      merchantName: 'SpendPause Market',
      productTitle: 'Studio Lite Wireless Earbuds',
      currency: 'ghs',
      totalMinor: 10000,
      trackedBalanceMinor: 62000,
      accountId: 'acc_bank',
      visibleSummaryText: [
        'Order Summary',
        'Studio Lite Wireless Earbuds - GH₵90.00',
        'Card number: 4242 4242 4242 4242',
        'Tracked balance: GH₵620',
        'Contact: ama@example.com or +233 24 123 4567',
        'Order Total: GH₵100.00',
      ].join('\n'),
    });

    expect(Object.keys(clean).sort()).toEqual([
      'currency',
      'discountMinor',
      'merchantName',
      'productTitle',
      'shippingMinor',
      'subtotalMinor',
      'totalMinor',
      'visibleSummaryText',
    ]);
    expect(clean.currency).toBe('GHS');
    expect(clean.visibleSummaryText).not.toContain('4242');
    expect(clean.visibleSummaryText).not.toContain('620');
    expect(clean.visibleSummaryText).not.toContain('ama@example.com');
    expect(clean.visibleSummaryText).not.toContain('+233');
    expect(clean.visibleSummaryText).toContain('Order Total: GH₵100.00');
  });
});

describe('Budget impact calculations (SpendPause timeline)', () => {
  const baseSummary: BudgetSummarySync = {
    ownerUid: 'user_1',
    sharingEnabled: true,
    revision: 3,
    currency: 'GHS',
    trackedBalanceMinor: 62000,
    upcomingBillsTotalMinor: 0,
    projectedAfterBillsMinor: 62000,
    categories: [
      {
        id: 'shopping',
        name: 'Shopping',
        period: 'monthly',
        spentMinor: 22000,
        limitMinor: 25000,
      },
    ],
    updatedAt: '2026-11-21T20:00:00.000Z',
  };

  it('projects GH₵520 after a GH₵100 checkout from GH₵620 tracked', () => {
    const impact = calculateBudgetImpact({
      summary: baseSummary,
      purchaseAmountMinor: 10000,
      purchaseCurrency: 'GHS',
      suggestedCategory: 'Shopping',
      nowMs: Date.parse('2026-11-21T20:30:00.000Z'),
    });

    expect(impact.hasBudgetSummary).toBe(true);
    expect(impact.isStale).toBe(false);
    expect(impact.projectedAfterPurchaseMinor).toBe(52000);
    expect(impact.matchedCategory?.remainingBeforeMinor).toBe(3000);
    expect(impact.matchedCategory?.overLimitByMinor).toBe(7000);
  });

  it('projects GH₵30 over Shopping limit for GH₵60 checkout when GH₵220/GH₵250 spent', () => {
    const impact = calculateBudgetImpact({
      summary: baseSummary,
      purchaseAmountMinor: 6000,
      purchaseCurrency: 'GHS',
      suggestedCategory: 'Shopping',
      nowMs: Date.parse('2026-11-21T20:30:00.000Z'),
    });

    expect(impact.matchedCategory?.remainingBeforeMinor).toBe(3000);
    expect(impact.matchedCategory?.overLimitByMinor).toBe(3000);
  });

  it('flags stale snapshot (>24h), revoked sharing, and currency mismatch cleanly', () => {
    const stale = calculateBudgetImpact({
      summary: baseSummary,
      purchaseAmountMinor: 10000,
      purchaseCurrency: 'GHS',
      suggestedCategory: 'Shopping',
      nowMs: Date.parse('2026-11-23T20:30:00.000Z'),
    });
    expect(stale.isStale).toBe(true);
    expect(stale.staleReason).toContain('24 hours');

    const revoked = calculateBudgetImpact({
      summary: { ...baseSummary, sharingEnabled: false },
      purchaseAmountMinor: 10000,
      purchaseCurrency: 'GHS',
      suggestedCategory: 'Shopping',
      nowMs: Date.parse('2026-11-21T20:30:00.000Z'),
    });
    expect(revoked.sharingRevoked).toBe(true);
    expect(revoked.projectedAfterPurchaseMinor).toBeNull();

    const mismatch = calculateBudgetImpact({
      summary: baseSummary,
      purchaseAmountMinor: 10000,
      purchaseCurrency: 'USD',
      suggestedCategory: 'Shopping',
      nowMs: Date.parse('2026-11-21T20:30:00.000Z'),
    });
    expect(mismatch.currencyMismatch).toBe(true);
    expect(mismatch.projectedAfterPurchaseMinor).toBeNull();
  });
});

describe('Real-store checkout text extraction (Amazon & Microsoft)', () => {
  it('extracts inline Amazon "Order total: GHS 673.61" and skips Total before tax', () => {
    const amazonText = [
      'Items (3): GHS 587.08',
      'Total before tax: GHS 587.08',
      'Estimated tax to be collected: GHS 52.20',
      'Order total: GHS 673.61',
    ].join('\n');

    const line = extractLabeledAmountFromText(
      amazonText,
      /\b(order\s+total|grand\s+total|total\s+to\s+pay|amount\s+due)\b/i,
      /\b(subtotal|before\s+tax)\b/i
    );
    expect(parseCurrencyAmountToMinor(line, 'USD')).toEqual({
      amountMinor: 67361,
      currency: 'GHS',
    });
  });

  it('extracts two-line Microsoft "Total:\\n$548.74"', () => {
    const msText = [
      'Order summary',
      'Items (1):',
      '$499.99',
      'Sales Tax:',
      '$48.75',
      'Total:',
      '$548.74',
    ].join('\n');

    const line = extractLabeledAmountFromText(
      msText,
      /^(?:estimated\s+)?total\s*:?/i,
      /\b(subtotal|before\s+tax)\b/i
    );
    expect(parseCurrencyAmountToMinor(line, 'USD')).toEqual({
      amountMinor: 54874,
      currency: 'USD',
    });
  });
});
