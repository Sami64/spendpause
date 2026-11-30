import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:spendpause_mobile/data/ai_model_config.dart';
import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/data/purchase_coach.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';
import 'package:spendpause_mobile/domain/sanitizer.dart';
import 'package:spendpause_mobile/ui/purchase_coach_screen.dart';

class FakeVerifiedNativeAiGateway implements SpendPauseAiGateway {
  FakeVerifiedNativeAiGateway({
    this.receiptSource = InferenceSource.onDevice,
    this.purchaseCheckSource = InferenceSource.onDevice,
  });

  final InferenceSource receiptSource;
  final InferenceSource purchaseCheckSource;

  @override
  Future<void> downloadLocalModel() async {}

  @override
  Future<NativeAiDiagnostics> getDiagnostics() async =>
      const NativeAiDiagnostics(
        platform: 'android',
        localModelAvailable: true,
        localModelDescription: 'Gemini Nano 4 (PREVIEW)',
        appCheckReady: true,
      );

  @override
  Future<ReceiptDraft> interpretPrivateReceipt({
    required String sourceChannel,
    String? rawText,
    String? imagePath,
    String fallbackCurrency = 'GHS',
    bool allowPhotoCloudFallback = false,
    bool retryPhotoInCloud = false,
  }) async {
    return ReceiptDraft(
      id: 'draft_${DateTime.now().microsecondsSinceEpoch}',
      merchant: 'Makola Fresh Mart',
      amountMinor: 8000,
      currency: fallbackCurrency,
      suggestedCategory: 'Groceries',
      occurredAt: DateTime(2026, 11, 21, 10, 14),
      inferenceSource: receiptSource,
      modelName: receiptSource == InferenceSource.onDevice
          ? 'gemini-nano-4-preview'
          : null,
      sourceHash: NativeSpendPauseAiGateway.computeSourceHash(
        rawText ?? 'rcpt',
      ),
      sourceChannel: sourceChannel,
      rawSnippet: rawText,
    );
  }

  @override
  Future<PurchaseCheckResult> checkPurchase({
    required String merchantName,
    required String productTitle,
    required String visibleSummaryText,
    required bool allowCloudFallback,
    String currency = 'GHS',
    int? totalMinor,
    String? imagePath,
    bool retryPhotoInCloud = false,
  }) async {
    return PurchaseCheckResult(
      productTitle: productTitle,
      merchantName: merchantName,
      amountMinor: totalMinor ?? 10000,
      currency: currency,
      suggestedCategory: 'Shopping',
      inferenceSource: purchaseCheckSource,
      modelName: purchaseCheckSource == InferenceSource.onDevice
          ? 'gemini-nano-4-preview'
          : 'gemini-3.5-flash-lite',
    );
  }

  @override
  Future<OnlineAlternativesResult> findCheaperOptions({
    required String productTitle,
    required String currency,
    required int currentAmountMinor,
  }) async => const OnlineAlternativesResult(
    query: 'Studio Lite Wireless Earbuds',
    summaryText: '• Option A: Basic Wireless Buds — GH₵75\n• Option B: Pocket Pods — GH₵82',
    sources: [
      SearchSourceLink(title: 'Shop Demo GH', uri: 'https://example.com/buds'),
    ],
    searchSuggestionsHtml: '<div>Google Search Suggestions</div>',
  );

  @override
  Future<({String? text, String? imagePath})?>
  consumePendingSharedContent() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'coach reports only local aggregates for the selected scenario',
    () async {
      sqfliteFfiInit();
      final db = await SpendPauseLocalDatabase.open(
        customPath: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      addTearDown(db.close);
      final controller = SpendPauseController(
        db: db,
        ai: FakeVerifiedNativeAiGateway(),
        sync: NoopSyncGateway(),
      );
      addTearDown(controller.dispose);
      final now = DateTime(2026, 11, 30);
      controller.accounts = [
        AccountRecord(
          id: 'private-account',
          name: 'Private bank',
          type: AccountType.bank,
          currency: 'GHS',
          openingBalanceMinor: 50000,
          createdAt: now,
        ),
      ];
      controller.obligations = [
        BillObligation(
          id: 'private-rent',
          title: 'Private landlord',
          amountMinor: 25000,
          currency: 'GHS',
          dueDate: now.add(const Duration(days: 2)),
        ),
        BillObligation(
          id: 'next-month',
          title: 'Later bill',
          amountMinor: 20000,
          currency: 'GHS',
          dueDate: now.add(const Duration(days: 12)),
        ),
      ];
      controller.categoryLimits = const [
        CategoryLimit(
          id: 'private-limit',
          category: 'Groceries',
          period: BudgetPeriod.weekly,
          limitMinor: 15000,
          currency: 'GHS',
        ),
      ];
      final facts = PurchaseCoachFacts(
        controller: controller,
        amountMinor: 10000,
        currency: 'GHS',
        category: 'Shopping',
        isEstimate: true,
      );
      final bills = facts.read(CoachTool.getUpcomingBills, now);
      expect(bills, {
        'currency': 'GHS',
        'purchaseMinor': 10000,
        'billWindowDays': 7,
        'billWindow': 'Logged unpaid bills due within 7 days, including overdue bills, in the selected currency.',
        'billsInOtherCurrenciesExcluded': 0,
        'unpaidBillsCount': 1,
        'unpaidBillsTotalMinor': 25000,
        'afterBillsWithoutPurchaseMinor': 25000,
        'afterBillsWithPurchaseMinor': 15000,
        'purchaseAmountIsEstimate': true,
      });
      final days = requestedCoachBillDays('What about in the next 30 days?');
      expect(days, 30);
      final month = facts.read(
        CoachTool.getUpcomingBills,
        now,
        billDays: days!,
      );
      expect(month['billWindowDays'], 30);
      expect(month['unpaidBillsCount'], 2);
      expect(month['unpaidBillsTotalMinor'], 45000);
      expect(month['afterBillsWithPurchaseMinor'], -5000);
      expect(
        facts.read(
          CoachTool.getCategoryLimitStatus,
          now,
          limitCategory: 'Groceries',
        ),
        {
          'currency': 'GHS',
          'purchaseAppliesToLimits': false,
          'limits': [
            {
              'period': 'weekly',
              'remainingMinor': 15000,
              'remainingAfterPurchaseMinor': 15000,
            },
          ],
          'purchaseAmountIsEstimate': true,
        },
      );

      final display = formatCoachSummary({
        'purchaseMinor': 85996,
        'balanceMinor': 981115,
      }, 'GHS');
      expect(display, {'purchase': 'GH₵859.96', 'balance': 'GH₵9,811.15'});

      const channel = MethodChannel('spendpause/test_local_purchase_coach');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var text = 'You can cover the logged bills.';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'askPurchaseCoachLocalOnly');
        final prompt = call.arguments['prompt'] as String;
        expect(prompt, contains('Can I cover my bills?'));
        expect(prompt, isNot(contains('Private bank')));
        expect(prompt, isNot(contains('Private landlord')));
        return {'text': text, 'modelName': 'gemini-nano-4-preview'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<LocalCoachAnswer?> ask() => askLocalPurchaseCoach(
        question: 'Can I cover my bills?',
        facts: facts,
        channel: channel,
      );
      expect(await ask(), (text: text, modelName: 'gemini-nano-4-preview'));
      text = 'NO_ANSWER.';
      expect(await ask(), isNull);
    },
  );

  testWidgets('coach retries the original question only after confirmation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = (await tester.runAsync(() async {
      sqfliteFfiInit();
      return SpendPauseLocalDatabase.open(
        customPath: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
    }))!;
    addTearDown(db.close);
    final controller = SpendPauseController(
      db: db,
      ai: FakeVerifiedNativeAiGateway(),
      sync: NoopSyncGateway(),
    );
    addTearDown(controller.dispose);
    const channel = MethodChannel('com.spendpause.app/ai_logic');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var localCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'askPurchaseCoachLocalOnly');
      localCalls++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final cloudQuestions = <String>[];
    final cloudHistories = <List<CoachExchange>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PurchaseCoachScreen(
          facts: PurchaseCoachFacts(
            controller: controller,
            amountMinor: 500,
            currency: 'USD',
            category: 'Shopping',
          ),
          cloudAnswer:
              ({
                required question,
                required modelName,
                required facts,
                required history,
              }) async* {
                cloudQuestions.add(question);
                cloudHistories.add(history);
                yield (tool: CoachTool.getUpcomingBills, text: null);
                yield (tool: null, text: 'Here is your budget comparison.');
              },
        ),
      ),
    );
    const question = 'Can I cover my bills?';
    await tester.enterText(find.byType(TextField), question);
    await tester.pumpAndSettle();
    final ask = find.byTooltip('Send question');
    await tester.ensureVisible(ask);
    await tester.tap(ask);
    await tester.pumpAndSettle();
    expect(localCalls, 1);
    expect(cloudQuestions, isEmpty);

    final retry = find.text('Retry with cloud AI');
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(cloudQuestions, isEmpty);

    await tester.tap(retry);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow for this chat'));
    await tester.pumpAndSettle();
    expect(localCalls, 1);
    expect(cloudQuestions, [question]);
    expect(find.text('Checked upcoming bills'), findsOneWidget);
    expect(
      find.text('Cloud AI · ${AiModelConfig.defaultModel}'),
      findsOneWidget,
    );
    const followUp = 'What if I skip it?';
    await tester.enterText(find.byType(TextField), followUp);
    await tester.pumpAndSettle();
    await tester.tap(ask);
    await tester.pumpAndSettle();
    expect(localCalls, 2);
    expect(cloudQuestions, [question, followUp]);
    expect(cloudHistories.last.single.question, question);
    expect(find.text(question), findsOneWidget);
    expect(find.text(followUp), findsOneWidget);
    expect(find.text('Cloud fallback on'), findsOneWidget);
  });

  test(
    'model configuration accepts Gemini IDs and falls back for invalid values',
    () {
      expect(AiModelConfig.resolve('gemini-4-hydrogen'), 'gemini-4-hydrogen');
      expect(AiModelConfig.resolve(''), AiModelConfig.defaultModel);
      expect(
        AiModelConfig.resolve('models/unexpected'),
        AiModelConfig.defaultModel,
      );
    },
  );

  sqfliteFfiInit();

  test('Checkpoint 2: Draft leaves GH₵700 unchanged until confirmed -> GH₵620, idempotent retry, duplicate attach, and GH₵100 check projects GH₵520', () async {
    final dir = await Directory.systemTemp.createTemp('spendpause_cp2_');
    final db = await SpendPauseLocalDatabase.open(
      customPath: '${dir.path}/cp2.db',
      factory: databaseFactoryFfi,
    );
    final controller = SpendPauseController(
      db: db,
      ai: FakeVerifiedNativeAiGateway(),
      sync: NoopSyncGateway(),
    );
    await controller.load();

    final now = DateTime(2026, 11, 21, 9, 0);
    await controller.completeOnboarding(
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
    expect(controller.primaryTrackedBalanceMinor, 70000);

    // 1. Receipt draft for GH₵80 leaves balance at GH₵700 until confirmed
    final draft1 = await controller.createDraftFromLocalInput(
      sourceChannel: 'sms',
      rawText: 'Debit Alert: GHS 80.00 spent at Makola Fresh Mart',
    );
    expect(draft1.inferenceSource, InferenceSource.onDevice);
    expect(
      draft1.inferenceSource.receiptBadgeLabel,
      'Processed on this device',
    );
    expect(controller.primaryTrackedBalanceMinor, 70000);
    expect(controller.transactions, isEmpty);

    // 2. Confirm draft -> updates balance ONCE to GH₵620
    final confirmed1 = await controller.confirmReceiptDraft(
      draft: draft1,
      selectedAccountId: 'acc_bank',
    );
    expect(confirmed1, isNotNull);
    expect(controller.primaryTrackedBalanceMinor, 62000);
    expect(controller.transactions.length, 1);

    // 3. Idempotent retry on same draft MUST NOT debit again
    final retryConfirm = await controller.confirmReceiptDraft(
      draft: draft1,
      selectedAccountId: 'acc_bank',
    );
    expect(retryConfirm, isNull);
    expect(controller.primaryTrackedBalanceMinor, 62000);
    expect(controller.transactions.length, 1);

    // 4. Duplicate email receipt for GH₵80 matches confirmed entry and attaches without debiting again
    final dupDraft = await controller.createDraftFromLocalInput(
      sourceChannel: 'email',
      rawText: 'Receipt from Makola Fresh Mart Total Paid: GH₵80.00',
    );
    final matchedTx = controller.findDuplicateForDraft(dupDraft);
    expect(matchedTx, isNotNull);
    await controller.attachDuplicateReceipt(
      draft: dupDraft,
      existingTx: matchedTx!,
    );
    expect(controller.primaryTrackedBalanceMinor, 62000);
    expect(controller.transactions.length, 1);
    expect(controller.transactions.first.attachedReceiptHashes.length, 2);

    // 5. GH₵100 purchase check projects GH₵520 and preserves GH₵620 while paused
    final check = await controller.runPurchaseCheck(
      merchantName: 'SpendPause Market',
      productTitle: 'Studio Lite Wireless Earbuds',
      visibleSummaryText: 'Order Total: GH₵100.00',
      totalMinor: 10000,
    );
    expect(check.amountMinor, 10000);
    expect(check.inferenceSource.purchaseCheckBadgeLabel, 'On-device AI');
    final projectedAfter =
        controller.primaryTrackedBalanceMinor! - check.amountMinor!;
    expect(projectedAfter, 52000);

    await controller.pausePurchase24h(
      title: check.productTitle,
      merchant: check.merchantName,
      amountMinor: check.amountMinor!,
      currency: check.currency,
      category: check.suggestedCategory,
      inferenceSource: check.inferenceSource,
      modelName: check.modelName,
    );
    expect(controller.primaryTrackedBalanceMinor, 62000);
    expect(controller.pausedItems.length, 1);
    expect(controller.pausedItems.first.status, PausedItemStatus.waiting);

    await db.close();
  });

  test(
    'Checkpoint 2: Cloud-eligible sanitizer strips private fields & balances',
    () {
      final clean = PurchaseSanitizer.sanitize(
        merchantName: 'SpendPause Market',
        productTitle: 'Earbuds',
        visibleSummaryText: 'Tracked balance: GH₵620\nCard number: 4242 4242 4242 4242\nContact: ama@example.com\nOrder Total: GH₵100.00',
        totalMinor: 10000,
      );

      expect(clean.visibleSummaryText, isNot(contains('620')));
      expect(clean.visibleSummaryText, isNot(contains('4242')));
      expect(clean.visibleSummaryText, isNot(contains('ama@example.com')));
      expect(clean.visibleSummaryText, contains('Order Total: GH₵100.00'));
    },
  );
}
