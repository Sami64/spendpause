import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';
import 'package:spendpause_mobile/domain/money.dart';

void main() {
  sqfliteFfiInit();

  Future<String> createTempDbPath(String name) async {
    final dir = await Directory.systemTemp.createTemp('spendpause_cp1_');
    return '${dir.path}/$name.db';
  }

  test('foreign receipts preserve the original and post the editable account debit', () async {
    final db = await SpendPauseLocalDatabase.open(
      customPath: await createTempDbPath('fx_receipt'),
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    final controller = SpendPauseController(
      db: db,
      ai: NativeSpendPauseAiGateway(enableFlutterCloudGrounding: false),
      sync: NoopSyncGateway(),
    );
    final now = DateTime(2026, 11, 30);
    await controller.completeOnboarding(
      openingAccounts: [
        AccountRecord(
          id: 'bank',
          name: 'Bank',
          type: AccountType.bank,
          currency: 'GHS',
          openingBalanceMinor: 100000,
          createdAt: now,
        ),
      ],
    );
    final draft = ReceiptDraft(
      id: 'draft_fx',
      merchant: 'Test purchase',
      amountMinor: 500,
      currency: 'EUR',
      suggestedCategory: 'Shopping',
      occurredAt: now,
      inferenceSource: InferenceSource.manual,
      sourceHash: 'fx-receipt',
      sourceChannel: 'camera',
    );

    await expectLater(controller.confirmReceiptDraft(draft: draft, selectedAccountId: 'bank'), throwsStateError);
    expect(controller.accountBalances['bank'], 100000);
    await controller.confirmReceiptDraft(
      draft: draft,
      selectedAccountId: 'bank',
      accountAmountMinor: 7500,
      accountCurrency: 'GHS',
      accountAmountEstimated: true,
    );

    final saved = controller.transactions.single;
    expect(saved.amountMinor, 500);
    expect(saved.currency, 'EUR');
    expect(saved.accountAmountEstimated, isTrue);
    expect(controller.accountBalances['bank'], 92500);
    expect(controller.expensesByCurrency, {'GHS': 7500});

    await controller.saveTransaction(saved.copyWith(
      accountAmountMinor: 7800,
      accountAmountEstimated: false,
    ));
    expect(controller.transactions.single.amountMinor, 500);
    expect(controller.transactions.single.accountAmountEstimated, isFalse);
    expect(controller.accountBalances['bank'], 92200);
  });

  test('Checkpoint 1: Opening balances (550+100+50 = GH₵700), empty history, and persistence across restart', () async {
    final dbPath = await createTempDbPath('restart_test');
    final db1 = await SpendPauseLocalDatabase.open(
      customPath: dbPath,
      factory: databaseFactoryFfi,
    );
    final c1 = SpendPauseController(
      db: db1,
      ai: NativeSpendPauseAiGateway(enableFlutterCloudGrounding: false),
      sync: NoopSyncGateway(),
    );
    await c1.load();

    final now = DateTime(2026, 11, 21, 10, 0);
    await c1.completeOnboarding(
      openingAccounts: [
        AccountRecord(
          id: 'acc_bank',
          name: 'Bank',
          type: AccountType.bank,
          currency: 'GHS',
          openingBalanceMinor: 55000,
          createdAt: now,
        ),
        AccountRecord(
          id: 'acc_momo',
          name: 'MoMo',
          type: AccountType.momo,
          currency: 'GHS',
          openingBalanceMinor: 10000,
          createdAt: now,
        ),
        AccountRecord(
          id: 'acc_cash',
          name: 'Cash',
          type: AccountType.cash,
          currency: 'GHS',
          openingBalanceMinor: 5000,
          createdAt: now,
        ),
      ],
    );

    expect(c1.onboardingComplete, isTrue);
    expect(c1.primaryTrackedBalanceMinor, 70000);
    expect(Money.format(c1.primaryTrackedBalanceMinor!), 'GH₵700');
    expect(c1.transactions, isEmpty);
    await db1.close();

    // Simulate app restart by reopening the same SQLite file
    final db2 = await SpendPauseLocalDatabase.open(
      customPath: dbPath,
      factory: databaseFactoryFfi,
    );
    final c2 = SpendPauseController(
      db: db2,
      ai: NativeSpendPauseAiGateway(enableFlutterCloudGrounding: false),
      sync: NoopSyncGateway(),
    );
    await c2.load();

    expect(c2.onboardingComplete, isTrue);
    expect(c2.accounts.length, 3);
    expect(c2.primaryTrackedBalanceMinor, 70000);
    await db2.close();
  });

  test('Checkpoint 1: Spending-only path transitions cleanly once opening balances exist', () async {
    final dbPath = await createTempDbPath('spending_only');
    final db = await SpendPauseLocalDatabase.open(
      customPath: dbPath,
      factory: databaseFactoryFfi,
    );
    final c = SpendPauseController(
      db: db,
      ai: NativeSpendPauseAiGateway(enableFlutterCloudGrounding: false),
      sync: NoopSyncGateway(),
    );
    await c.load();

    await c.completeOnboarding(openingAccounts: const []);
    expect(c.isSpendingOnlyMode, isTrue);
    expect(c.primaryTrackedBalanceMinor, isNull);

    await c.saveTransaction(
      TransactionRecord(
        id: 'tx_1',
        type: TransactionType.expense,
        amountMinor: 4500,
        currency: 'GHS',
        merchant: 'Lunch Spot',
        category: 'Dining',
        occurredAt: DateTime(2026, 11, 21),
      ),
    );
    expect(c.expensesByCurrency['GHS'], 4500);

    // Later user adds opening balance
    await c.addOrUpdateAccount(
      AccountRecord(
        id: 'acc_momo',
        name: 'MoMo',
        type: AccountType.momo,
        currency: 'GHS',
        openingBalanceMinor: 20000,
        createdAt: DateTime(2026, 11, 21),
      ),
    );
    expect(c.isSpendingOnlyMode, isFalse);
    expect(c.primaryTrackedBalanceMinor, 20000);
    await db.close();
  });

  test('Checkpoint 1: Ledger arithmetic on income, refunds, transfers with fee, edits, reconciliation, and multi-currency', () async {
    final dbPath = await createTempDbPath('arithmetic');
    final db = await SpendPauseLocalDatabase.open(
      customPath: dbPath,
      factory: databaseFactoryFfi,
    );
    final c = SpendPauseController(
      db: db,
      ai: NativeSpendPauseAiGateway(enableFlutterCloudGrounding: false),
      sync: NoopSyncGateway(),
    );
    await c.load();

    final now = DateTime(2026, 11, 21);
    await c.completeOnboarding(
      openingAccounts: [
        AccountRecord(
          id: 'acc_bank',
          name: 'Bank',
          type: AccountType.bank,
          currency: 'GHS',
          openingBalanceMinor: 55000,
          createdAt: now,
        ),
        AccountRecord(
          id: 'acc_momo',
          name: 'MoMo',
          type: AccountType.momo,
          currency: 'GHS',
          openingBalanceMinor: 10000,
          createdAt: now,
        ),
        AccountRecord(
          id: 'acc_usd',
          name: 'USD Card',
          type: AccountType.bank,
          currency: 'USD',
          openingBalanceMinor: 5000, // $50
          createdAt: now,
        ),
      ],
    );

    // Currencies stay strictly separate
    expect(c.trackedTotalsByCurrency['GHS'], 65000);
    expect(c.trackedTotalsByCurrency['USD'], 5000);

    // Income +GH₵150 to Bank -> Bank 700, Total GHS 800
    await c.saveTransaction(
      TransactionRecord(
        id: 'tx_inc',
        type: TransactionType.income,
        amountMinor: 15000,
        currency: 'GHS',
        merchant: 'Freelance',
        category: 'Income',
        occurredAt: now,
        accountId: 'acc_bank',
      ),
    );
    expect(c.trackedTotalsByCurrency['GHS'], 80000);

    // Transfer GH₵200 Bank -> MoMo with GH₵2 fee -> Bank 498, MoMo 300, Total GHS 798
    await c.recordTransfer(
      fromAccountId: 'acc_bank',
      toAccountId: 'acc_momo',
      amountMinor: 20000,
      currency: 'GHS',
      feeMinor: 200,
      occurredAt: now,
    );
    expect(c.accountBalances['acc_bank'], 49800);
    expect(c.accountBalances['acc_momo'], 30000);
    expect(c.trackedTotalsByCurrency['GHS'], 79800);

    // Refund +GH₵20 to MoMo -> MoMo 320, Total GHS 818
    final refund = TransactionRecord(
      id: 'tx_ref',
      type: TransactionType.refund,
      amountMinor: 2000,
      currency: 'GHS',
      merchant: 'Store Refund',
      category: 'Refund',
      occurredAt: now,
      accountId: 'acc_momo',
    );
    await c.saveTransaction(refund);
    expect(c.trackedTotalsByCurrency['GHS'], 81800);

    // Edit confirmed refund from GH₵20 to GH₵30 -> Total GHS 828
    await c.saveTransaction(refund.copyWith(amountMinor: 3000));
    expect(c.trackedTotalsByCurrency['GHS'], 82800);

    // Reconcile MoMo from 330 to 310 -> delta -20, Total GHS 808
    final momo = c.accounts.firstWhere((a) => a.id == 'acc_momo');
    await c.reconcileAccountBalance(account: momo, actualBalanceMinor: 31000);
    expect(c.accountBalances['acc_momo'], 31000);
    expect(c.trackedTotalsByCurrency['GHS'], 80800);

    await db.close();
  });
}
