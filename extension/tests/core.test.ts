import { estimateCheckoutImpact } from '../src/core/budgetEstimate';
import { describe, it, expect } from 'vitest';
import { formatMinorUnits, parseCurrencyAmountToMinor } from '../src/core/money';
import { sanitizeCheckoutItems, sanitizeCheckoutPayload } from '../src/core/sanitizer';
import { calculateBudgetImpact } from '../src/core/budgetMath';
import { checkoutPriceTokens, resolveCheckoutTotal } from '../src/core/checkoutTotal';
import { extractLabeledAmountFromText } from '../src/core/checkoutDetector';
import { checkoutSearchTitle, needsSearchProduct, parsePriceSearchText } from '../src/core/priceSearch';
import type { BudgetSummarySync } from '../src/core/types';

describe('Money minor units & formatting', () => {
  it('reads the labelled cart subtotal before applicable taxes', () => {
    const text = 'Subtotal (1 item)\n$31.49\nBefore applicable taxes\nCheckout';
    const subtotal = extractLabeledAmountFromText(text, /\bsubtotal\b/i);
    expect(checkoutPriceTokens(subtotal)).toEqual(['$31.49']);
    expect(parseCurrencyAmountToMinor(checkoutPriceTokens(subtotal)[0], 'USD')).toEqual({
      amountMinor: 3149,
      currency: 'USD',
    });
  });

  it('formats GHS amounts cleanly without trailing .00', () => {
    expect(formatMinorUnits(70000, 'GHS')).toBe('GH₵\u00a0700');
    expect(formatMinorUnits(12500, 'GHC')).toBe('GH₵\u00a0125');
    expect(formatMinorUnits(10050, 'GHS')).toBe('GH₵\u00a0100.50');
    expect(formatMinorUnits(-3000, 'GHS')).toBe('-GH₵\u00a030');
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
    expect(parseCurrencyAmountToMinor('GHC125', 'USD')).toEqual({ amountMinor: 12500, currency: 'GHS' });
    expect(extractLabeledAmountFromText('Order total\nGHC 125', /^Order total/i)).toBe('Order total GHC 125');
    expect(
      parseCurrencyAmountToMinor('Estimated GH₵120 - GH₵145 (calculated later)')
    ).toBeNull();
  });

  it('detects a standalone Ghana cedi symbol without relying on the store domain', () => {
    const line = extractLabeledAmountFromText('Cart Subtotal\n₵ 525.00\nTotal\n₵ 515.00\nSaved ₵ 10.00', /^Total$/i);
    expect(parseCurrencyAmountToMinor(line, 'USD')).toEqual({ amountMinor: 51500, currency: 'GHS' });
    expect(parseCurrencyAmountToMinor('₵ 500.00 - ₵ 515.00', 'USD')).toBeNull();
  });
});

describe('Price search', () => {
  it('asks for a product when checkout only provides a generic title', () => {
    expect(needsSearchProduct('Jumia Ghana Checkout Order')).toBe(true);
    expect(needsSearchProduct('Studio Lite earbuds')).toBe(false);
  });

  it('keeps Xbox price searches on the matching platform', () => {
    expect(checkoutSearchTitle('Cyberpunk 2077', 'https://www.xbox.com/en-US/checkout'))
      .toBe('Cyberpunk 2077 for Xbox');
    expect(checkoutSearchTitle('Cyberpunk 2077', 'https://example.test/checkout'))
      .toBe('Cyberpunk 2077');
  });

  it('reads new offer headings and previously saved bullet lists', () => {
    const text = '### Store A — earbuds\nPrice: GHC 99\nNote: Delivery extra.\n' +
      '* **Store B**\n  * **Typical price:** GHS 105\n  * **Why it saves money:** Store pickup.';
    expect(parsePriceSearchText(text)).toEqual([
      { kind: 'offer', title: 'Store A — earbuds', price: 'GH₵\u00a099', note: 'Delivery extra.' },
      { kind: 'offer', title: 'Store B', price: 'GH₵\u00a0105', note: 'Store pickup.' },
    ]);
  });

  it('ties a listing link to the cited offer only', () => {
    const summary = '### Shop A — router\nPrice: GHS 95\nNote: Pickup available.\n\n' +
      '### Shop B — router\nPrice: GHS 110\nNote: Delivery included.';
    const blocks = parsePriceSearchText(summary, [
      { text: 'Price: GHS 110', source: { title: 'Shop B', uri: 'https://shop-b.example/router' } },
      { text: 'Price: GHS 95', source: { title: 'Shop A', uri: 'https://shop-a.example/router' } },
      { text: 'Note: Delivery included.', source: { title: 'Unexpected', uri: 'javascript:alert(1)' } },
    ]);
    expect(blocks).toMatchObject([
      { title: 'Shop A — router', listingUrl: 'https://shop-a.example/router' },
      { title: 'Shop B — router', listingUrl: 'https://shop-b.example/router' },
    ]);
  });
});

describe('Cloud-eligible payload sanitizer allowlist', () => {
  it('preserves a battery capacity next to a model number while redacting a phone number', () => {
    const title = 'PowerJet 501 50000mAh 85W Fast Charging Power Bank';
    const item = { title, currency: 'GHS', amountMinor: 52500 };
    const clean = sanitizeCheckoutPayload({ productTitle: title, visibleSummaryText: `${title}\nContact: 024 123 4567` });
    expect(clean.productTitle).toBe(title);
    expect(clean.visibleSummaryText).toBe(`${title}\nContact: [redacted]`);
    expect(sanitizeCheckoutItems([item])).toEqual([item]);
  });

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
      purchaseCurrency: 'GHC',
      suggestedCategory: 'Shopping',
      nowMs: Date.parse('2026-11-21T20:30:00.000Z'),
    });

    expect(impact.hasBudgetSummary).toBe(true);
    expect(impact.isStale).toBe(false);
    expect(impact.currencyMismatch).toBe(false);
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


describe('Checkout total confirmation', () => {
  const model = { isCheckout: true, amountMinor: 10000, currency: 'GHS', confidence: 0.9 };

  it('accepts a model total grounded in a payment action on an unfamiliar checkout', () => {
    const evidence = sanitizeCheckoutPayload({ currency: 'GHS', visibleSummaryText: 'Pay now: GH₵100' });
    expect(resolveCheckoutTotal(evidence, model)).toEqual({
      amountMinor: 10000, currency: 'GHS', needsManualTotal: false,
    });
  });

  it('requires confirmation for disagreements, competing totals, and unrelated numbers', () => {
    const disagrees = sanitizeCheckoutPayload({ currency: 'GHS', totalMinor: 12000 });
    expect(resolveCheckoutTotal(disagrees, model)).toEqual({
      amountMinor: 12000, currency: 'GHS', needsManualTotal: true,
    });
    for (const visibleSummaryText of [
      'Pay now: GH₵100 - GH₵120',
      'Pay now: GH₵100\nAmount due: GH₵120',
      'Subtotal: GH₵100',
      'Pay now: GH₵1000',
    ]) {
      const evidence = sanitizeCheckoutPayload({ currency: 'GHS', visibleSummaryText });
      expect(resolveCheckoutTotal(evidence, model).needsManualTotal).toBe(true);
    }
  });
});


it('retains the currency printed on non-USD checkouts', () => {
  expect(parseCurrencyAmountToMinor('KES 300', 'USD')).toEqual({ amountMinor: 30000, currency: 'KES' });
  expect(parseCurrencyAmountToMinor('CA$12.50', 'USD')).toEqual({ amountMinor: 1250, currency: 'CAD' });
});

it('uses a reference-rate estimate for a foreign-currency checkout projection', async () => {
  const summary: BudgetSummarySync = {
    ownerUid: 'test-owner', revision: 1,
    currency: 'GHS', trackedBalanceMinor: 100000, upcomingBillsTotalMinor: 10000,
    projectedAfterBillsMinor: 90000, sharingEnabled: true,
    categories: [], updatedAt: new Date().toISOString(),
  };
  const impact = await estimateCheckoutImpact({
    summary, purchaseAmountMinor: 500, purchaseCurrency: 'EUR', suggestedCategory: 'Shopping',
  }, async (from, to) => {
    expect([from, to]).toEqual(['EUR', 'GHS']);
    return 15;
  });
  expect(impact.conversionEstimated).toBe(true);
  expect(impact.currency).toBe('GHS');
  expect(impact.projectedAfterPurchaseMinor).toBe(92500);
  expect(impact.projectedAfterBillsAndPurchaseMinor).toBe(82500);
});
