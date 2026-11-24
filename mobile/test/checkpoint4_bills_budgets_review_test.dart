import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';

void main() {
  sqfliteFfiInit();

  test('Checkpoint 4: Category limits (GH₵220/GH₵250 -> GH₵30 left; GH₵60 check -> GH₵30 over), Bills (GH₵300 from GH₵585 -> GH₵285), and Month Rollover', () async {
    final dir = await Directory.systemTemp.createTemp('spendpause_cp4_');
    final db = await SpendPauseLocalDatabase.open(
      customPath: '${dir.path}/cp4.db',
      factory: databaseFactoryFfi,
    );
    final c = SpendPauseController(
      db: db,
      ai: NativeSpendPauseAiGateway(enableFlutterCloudGrounding: false),
      sync: NoopSyncGateway(),
    );
    await c.load();

    final nov15 = DateTime(2026, 11, 15, 12, 0);
    await c.completeOnboarding(
      openingAccounts: [
        AccountRecord(
          id: 'acc_bank',
          name: 'Bank',
          type: AccountType.bank,
          currency: 'GHS',
          openingBalanceMinor: 80500, // 805 - 220 shopping = 585 tracked!
          createdAt: DateTime(2026, 11, 1),
        ),
      ],
    );

    // Add GH₵250 monthly Shopping limit
    await c.saveCategoryLimit(
      const CategoryLimit(
        id: 'lim_shopping_monthly',
        category: 'Shopping',
        period: BudgetPeriod.monthly,
        limitMinor: 25000,
        currency: 'GHS',
      ),
    );

    // Confirm GH₵220 in Shopping -> tracked becomes GH₵585
    await c.saveTransaction(
      TransactionRecord(
        id: 'tx_shop_220',
        type: TransactionType.expense,
        amountMinor: 22000,
        currency: 'GHS',
        merchant: 'Accra Mall',
        category: 'Shopping',
        occurredAt: nov15,
        accountId: 'acc_bank',
      ),
    );

    expect(c.primaryTrackedBalanceMinor, 58500);
    final novLimits = c.currentCategoryLimitStatuses(nov15);
    expect(novLimits.length, 1);
    expect(novLimits.first.spentMinor, 22000);
    expect(novLimits.first.remainingMinor, 3000); // GH₵30 remaining
    expect(novLimits.first.projectedOverBy(6000), 3000); // GH₵60 checkout -> GH₵30 over

    // Add GH₵300 upcoming bill -> projected remaining = GH₵285 from GH₵585 tracked
    final bill = BillObligation(
      id: 'bill_ecg_300',
      title: 'ECG Prepaid',
      amountMinor: 30000,
      currency: 'GHS',
      dueDate: DateTime(2026, 11, 28),
    );
    await c.saveBill(bill);
    expect(c.primaryTrackedBalanceMinor, 58500);
    expect(c.primaryUpcomingBillsMinor, 30000);
    expect(c.projectedAfterBillsMinor, 28500);

    // Mark bill paid -> leaves GH₵285 tracked and closes obligation atomically
    await c.markBillPaid(
      bill: bill,
      accountId: 'acc_bank',
      paidAt: DateTime(2026, 11, 22),
    );
    expect(c.primaryTrackedBalanceMinor, 28500);
    expect(c.primaryUpcomingBillsMinor, 0);
    expect(
      c.obligations.firstWhere((b) => b.id == 'bill_ecg_300').status,
      ObligationStatus.paid,
    );

    // November monthly review
    final novReview = c.reviewFor(BudgetPeriod.monthly, DateTime(2026, 11, 25));
    expect(novReview.periodKey, '2026-11');
    expect(novReview.beginningBalanceMinor, 80500);
    expect(novReview.ordinaryExpensesMinor, 22000);
    expect(novReview.billsPaidMinor, 30000);
    expect(novReview.closingBalanceMinor, 28500);

    // Month rollover into December:
    // - Account balance carries forward (beginning = GH₵285)
    // - Shopping category limit resets to GH₵0 spent (GH₵250 remaining)
    // - Prior period comparison now exists (November total outflows = GH₵520)
    final dec02 = DateTime(2026, 12, 2);
    final decLimits = c.currentCategoryLimitStatuses(dec02);
    expect(decLimits.first.spentMinor, 0);
    expect(decLimits.first.remainingMinor, 25000);

    final decReview = c.reviewFor(BudgetPeriod.monthly, dec02);
    expect(decReview.periodKey, '2026-12');
    expect(decReview.beginningBalanceMinor, 28500);
    expect(decReview.closingBalanceMinor, 28500);
    expect(decReview.categoryTotalsMinor, isEmpty);
    expect(decReview.previousPeriodExpensesMinor, 52000);

    await db.close();
  });
}
