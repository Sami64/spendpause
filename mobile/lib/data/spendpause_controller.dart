import 'package:flutter/foundation.dart';

import '../domain/ledger_engine.dart';
import '../domain/models.dart';
import 'firebase_sync_service.dart';
import 'local_database.dart';
import 'native_ai_bridge.dart';

class SpendPauseController extends ChangeNotifier {
  SpendPauseController({
    required this.db,
    required this.ai,
    required this.sync,
  });

  final SpendPauseLocalDatabase db;
  final SpendPauseAiGateway ai;
  final SpendPauseSyncGateway sync;

  bool onboardingComplete = false;
  bool sharingEnabled = false;
  bool cloudFallbackOptIn = true;
  bool notificationsOptIn = false;
  bool emailImportConnected = false;
  String? connectedEmailAddress;
  int? paydayDayOfMonth;
  String primaryCurrency = 'GHS';
  int syncRevision = 0;
  DateTime? lastSyncedAt;
  String? lastSyncError;

  List<AccountRecord> accounts = const [];
  List<TransactionRecord> transactions = const [];
  List<ReceiptDraft> pendingDrafts = const [];
  List<BillObligation> obligations = const [];
  List<CategoryLimit> categoryLimits = const [];
  List<PausedPurchase> pausedItems = const [];

  Future<void> load() async {
    onboardingComplete = (await db.getSetting('onboarding_complete')) == 'true';
    sharingEnabled = (await db.getSetting('sharing_enabled')) == 'true';
    cloudFallbackOptIn = (await db.getSetting('cloud_fallback_opt_in')) != 'false';
    notificationsOptIn = (await db.getSetting('notifications_opt_in')) == 'true';
    emailImportConnected = (await db.getSetting('email_import_connected')) == 'true';
    connectedEmailAddress = await db.getSetting('connected_email_address');
    paydayDayOfMonth = int.tryParse((await db.getSetting('payday_day')) ?? '');
    primaryCurrency = (await db.getSetting('primary_currency')) ?? 'GHS';
    syncRevision = int.tryParse((await db.getSetting('sync_revision')) ?? '0') ?? 0;

    accounts = await db.getAccounts();
    transactions = await db.getTransactions();
    pendingDrafts = await db.getPendingDrafts();
    obligations = await db.getObligations();
    categoryLimits = await db.getCategoryLimits();
    pausedItems = await db.getPausedItems();
    notifyListeners();
  }

  Map<String, int> get accountBalances => LedgerEngine.computeAccountBalances(
        accounts: accounts,
        transactions: transactions,
      );

  Map<String, int> get trackedTotalsByCurrency =>
      LedgerEngine.trackedTotalsByCurrency(
        accounts: accounts,
        transactions: transactions,
      );

  Map<String, int> get expensesByCurrency =>
      LedgerEngine.confirmedExpensesByCurrency(transactions);

  bool get isSpendingOnlyMode => accounts.isEmpty;

  int? get primaryTrackedBalanceMinor =>
      trackedTotalsByCurrency[primaryCurrency.toUpperCase()];

  int get primaryUpcomingBillsMinor => LedgerEngine.upcomingBillsTotalMinor(
        obligations: obligations,
        currency: primaryCurrency,
      );

  int? get projectedAfterBillsMinor {
    final tracked = primaryTrackedBalanceMinor;
    if (tracked == null) return null;
    return tracked - primaryUpcomingBillsMinor;
  }

  List<CategoryLimitStatus> currentCategoryLimitStatuses([DateTime? now]) =>
      LedgerEngine.computeCategoryLimits(
        limits: categoryLimits,
        transactions: transactions,
        now: now ?? DateTime.now(),
      );

  PeriodReviewSummary reviewFor(BudgetPeriod period, [DateTime? now]) =>
      LedgerEngine.buildPeriodReview(
        period: period,
        referenceDate: now ?? DateTime.now(),
        currency: primaryCurrency,
        accounts: accounts,
        transactions: transactions,
      );

  // --- Onboarding & Accounts (Checkpoint 1) ---

  Future<void> completeOnboarding({
    required List<AccountRecord> openingAccounts,
    List<BillObligation> initialBills = const [],
    List<CategoryLimit> initialLimits = const [],
    int? paydayDay,
    String currency = 'GHS',
  }) async {
    primaryCurrency = currency.toUpperCase();
    paydayDayOfMonth = paydayDay;

    for (final acc in openingAccounts) {
      await db.upsertAccount(acc);
    }
    for (final bill in initialBills) {
      await db.upsertObligation(bill);
    }
    for (final limit in initialLimits) {
      await db.upsertCategoryLimit(limit);
    }

    await db.setSetting('primary_currency', primaryCurrency);
    if (paydayDay != null) {
      await db.setSetting('payday_day', paydayDay.toString());
    }
    await db.setSetting('onboarding_complete', 'true');
    await load();
    await maybeSyncBudgetSummary();
  }

  Future<void> addOrUpdateAccount(AccountRecord account) async {
    await db.upsertAccount(account);
    await load();
    await maybeSyncBudgetSummary();
  }

  Future<void> reconcileAccountBalance({
    required AccountRecord account,
    required int actualBalanceMinor,
  }) async {
    final current = accountBalances[account.id] ?? account.openingBalanceMinor;
    final delta = actualBalanceMinor - current;
    if (delta == 0) return;

    await db.upsertTransaction(
      TransactionRecord(
        id: 'adj_${DateTime.now().microsecondsSinceEpoch}',
        type: TransactionType.adjustment,
        amountMinor: delta,
        currency: account.currency,
        merchant: 'Balance reconciliation (${account.name})',
        category: 'Reconciliation',
        occurredAt: DateTime.now(),
        accountId: account.id,
        inferenceSource: InferenceSource.manual,
      ),
    );
    await load();
    await maybeSyncBudgetSummary();
  }

  // --- Confirmed Transactions & Transfers (Checkpoint 1) ---

  Future<void> saveTransaction(TransactionRecord tx) async {
    await db.upsertTransaction(tx);
    await load();
    await maybeSyncBudgetSummary();
  }

  Future<void> recordTransfer({
    required String fromAccountId,
    required String toAccountId,
    required int amountMinor,
    required String currency,
    int feeMinor = 0,
    DateTime? occurredAt,
  }) async {
    await db.upsertTransaction(
      TransactionRecord(
        id: 'trf_${DateTime.now().microsecondsSinceEpoch}',
        type: TransactionType.transfer,
        amountMinor: amountMinor,
        currency: currency,
        merchant: 'Account transfer',
        category: 'Transfer',
        occurredAt: occurredAt ?? DateTime.now(),
        accountId: fromAccountId,
        toAccountId: toAccountId,
        feeMinor: feeMinor,
        inferenceSource: InferenceSource.manual,
      ),
    );
    await load();
    await maybeSyncBudgetSummary();
  }

  Future<void> deleteTransaction(String id) async {
    await db.deleteTransaction(id);
    await load();
    await maybeSyncBudgetSummary();
  }

  // --- Receipt Drafts & Duplicate Attachment (Checkpoint 2 & 5) ---

  Future<ReceiptDraft> createDraftFromLocalInput({
    required String sourceChannel,
    String? rawText,
    String? imagePath,
  }) async {
    final draft = await ai.interpretPrivateReceipt(
      sourceChannel: sourceChannel,
      rawText: rawText,
      imagePath: imagePath,
      fallbackCurrency: primaryCurrency,
    );
    if (draft.errorMessage == null || draft.amountMinor > 0) {
      await db.upsertDraft(draft);
      await load();
    }
    return draft;
  }

  TransactionRecord? findDuplicateForDraft(ReceiptDraft draft) =>
      LedgerEngine.findDuplicateMatch(draft: draft, transactions: transactions);

  /// Confirms a receipt draft once into the ledger, updating balances atomically.
  Future<TransactionRecord?> confirmReceiptDraft({
    required ReceiptDraft draft,
    String? selectedAccountId,
    TransactionType type = TransactionType.expense,
  }) async {
    final tx = TransactionRecord(
      id: 'tx_from_${draft.id}',
      type: type,
      amountMinor: draft.amountMinor,
      currency: draft.currency,
      merchant: draft.merchant,
      category: draft.suggestedCategory,
      occurredAt: draft.occurredAt,
      accountId: selectedAccountId ?? draft.accountId,
      inferenceSource: draft.inferenceSource,
      modelName: draft.modelName,
      sourceHash: draft.sourceHash,
      attachedReceiptHashes: [draft.sourceHash],
      note: draft.itemSummary.isEmpty ? null : draft.itemSummary,
    );

    final confirmed = await db.confirmDraftAtomically(
      draft: draft.copyWith(accountId: selectedAccountId ?? draft.accountId),
      transaction: tx,
    );
    await load();
    await maybeSyncBudgetSummary();
    return confirmed;
  }

  Future<void> discardReceiptDraft(String draftId) async {
    await db.deleteDraft(draftId);
    await load();
  }

  Future<void> attachDuplicateReceipt({
    required ReceiptDraft draft,
    required TransactionRecord existingTx,
  }) async {
    await db.attachDraftToExistingTransaction(
      draft: draft,
      existingTx: existingTx,
    );
    await load();
  }

  // --- Purchase Check & Paused Items (Checkpoint 2, 3, 5) ---

  Future<PurchaseCheckResult> runPurchaseCheck({
    required String merchantName,
    required String productTitle,
    required String visibleSummaryText,
    String? currency,
    int? totalMinor,
    String? imagePath,
  }) {
    return ai.checkPurchase(
      merchantName: merchantName,
      productTitle: productTitle,
      visibleSummaryText: visibleSummaryText,
      allowCloudFallback: cloudFallbackOptIn,
      currency: currency ?? primaryCurrency,
      totalMinor: totalMinor,
      imagePath: imagePath,
    );
  }

  Future<PausedPurchase> pausePurchase24h({
    required String title,
    required String merchant,
    required int amountMinor,
    required String currency,
    required String category,
    required InferenceSource inferenceSource,
    String? modelName,
    String? productUrl,
  }) async {
    final now = DateTime.now();
    final item = PausedPurchase(
      id: 'pause_${now.microsecondsSinceEpoch}',
      ownerUid: sync.currentUid ?? 'local-unpaired',
      title: title,
      merchant: merchant,
      amountMinor: amountMinor,
      currency: currency.toUpperCase(),
      category: category,
      status: PausedItemStatus.waiting,
      sourceClient: 'mobile',
      inferenceSource: inferenceSource,
      modelName: modelName,
      productUrl: productUrl,
      createdAt: now,
      remindAt: now.add(const Duration(hours: 24)),
      updatedAt: now,
    );

    await db.upsertPausedItem(item);
    await load();
    if (sync.isSignedIn) {
      try {
        await sync.pushPausedItem(item);
      } catch (e) {
        lastSyncError = e.toString();
      }
    }
    return item;
  }

  Future<void> updatePausedItemStatus({
    required PausedPurchase item,
    required PausedItemStatus status,
    String? paidAccountId,
  }) async {
    final updated = item.copyWith(
      status: status,
      updatedAt: DateTime.now(),
    );
    await db.upsertPausedItem(updated);

    if (status == PausedItemStatus.bought) {
      await db.upsertTransaction(
        TransactionRecord(
          id: 'bought_${item.id}',
          type: TransactionType.expense,
          amountMinor: item.amountMinor,
          currency: item.currency,
          merchant: item.merchant,
          category: item.category,
          occurredAt: DateTime.now(),
          accountId: paidAccountId ?? (accounts.isNotEmpty ? accounts.first.id : null),
          inferenceSource: item.inferenceSource,
          modelName: item.modelName,
          note: 'Confirmed from paused item: ${item.title}',
        ),
      );
    }

    await load();
    if (sync.isSignedIn) {
      try {
        await sync.pushPausedItem(updated);
      } catch (e) {
        lastSyncError = e.toString();
      }
    }
    await maybeSyncBudgetSummary();
  }

  Future<void> addGoalContribution({
    required PausedPurchase item,
    required int contributionMinor,
  }) async {
    if (contributionMinor <= 0) return;
    final updated = item.copyWith(
      goalSetAsideMinor: item.goalSetAsideMinor + contributionMinor,
      updatedAt: DateTime.now(),
    );
    await db.upsertPausedItem(updated);
    await load();
  }

  // --- Bills & Category Limits (Checkpoint 4) ---

  Future<void> saveBill(BillObligation bill) async {
    await db.upsertObligation(bill);
    await load();
    await maybeSyncBudgetSummary();
  }

  Future<void> markBillPaid({
    required BillObligation bill,
    required String accountId,
    DateTime? paidAt,
  }) async {
    final tx = TransactionRecord(
      id: 'billpay_${bill.id}',
      type: TransactionType.billPayment,
      amountMinor: bill.amountMinor,
      currency: bill.currency,
      merchant: bill.title,
      category: 'Bills & Utilities',
      occurredAt: paidAt ?? DateTime.now(),
      accountId: accountId,
      obligationId: bill.id,
      inferenceSource: InferenceSource.manual,
    );
    await db.markObligationPaidAtomically(bill: bill, paymentTx: tx);
    await load();
    await maybeSyncBudgetSummary();
  }

  Future<void> saveCategoryLimit(CategoryLimit limit) async {
    await db.upsertCategoryLimit(limit);
    await load();
    await maybeSyncBudgetSummary();
  }

  Future<void> deleteCategoryLimit(String id) async {
    await db.deleteCategoryLimit(id);
    await load();
    await maybeSyncBudgetSummary();
  }

  // --- Pairing, Sync & Settings (Checkpoint 3 & 5) ---

  Future<void> setCloudFallbackOptIn(bool value) async {
    cloudFallbackOptIn = value;
    await db.setSetting('cloud_fallback_opt_in', value.toString());
    notifyListeners();
  }

  Future<void> setNotificationsOptIn(bool value) async {
    notificationsOptIn = value;
    await db.setSetting('notifications_opt_in', value.toString());
    notifyListeners();
  }

  Future<void> setEmailImportConnection({
    required bool connected,
    String? emailAddress,
  }) async {
    emailImportConnected = connected;
    connectedEmailAddress = connected ? emailAddress : null;
    await db.setSetting('email_import_connected', connected.toString());
    await db.setSetting('connected_email_address', connected ? (emailAddress ?? '') : '');
    notifyListeners();
  }

  Future<void> setSharingEnabled(bool enabled) async {
    sharingEnabled = enabled;
    await db.setSetting('sharing_enabled', enabled.toString());
    if (enabled) {
      await maybeSyncBudgetSummary(force: true);
    } else if (sync.isSignedIn) {
      syncRevision += 1;
      await db.setSetting('sync_revision', syncRevision.toString());
      try {
        await sync.revokeBudgetSummary(
          nextRevision: syncRevision,
          currency: primaryCurrency,
        );
        lastSyncError = null;
      } catch (e) {
        lastSyncError = e.toString();
      }
    }
    notifyListeners();
  }

  Future<void> maybeSyncBudgetSummary({bool force = false}) async {
    if ((!sharingEnabled && !force) || !sync.isSignedIn) return;
    syncRevision += 1;
    await db.setSetting('sync_revision', syncRevision.toString());

    final payload = LedgerEngine.buildSyncedBudgetSummary(
      ownerUid: sync.currentUid!,
      sharingEnabled: sharingEnabled,
      revision: syncRevision,
      primaryCurrency: primaryCurrency,
      accounts: accounts,
      transactions: transactions,
      obligations: obligations,
      limits: categoryLimits,
      now: DateTime.now(),
    );

    try {
      await sync.publishBudgetSummary(payload);
      lastSyncedAt = DateTime.now();
      lastSyncError = null;
    } catch (e) {
      lastSyncError = e.toString();
    }
    notifyListeners();
  }

  Future<void> pullSyncedPausedItemsFromChrome() async {
    if (!sync.isSignedIn) return;
    try {
      final remote = await sync.pullPausedItems();
      for (final item in remote) {
        await db.upsertPausedItem(item);
      }
      await load();
      lastSyncedAt = DateTime.now();
      lastSyncError = null;
    } catch (e) {
      lastSyncError = e.toString();
    }
    notifyListeners();
  }

  Future<void> signOutAndDisableSync() async {
    await sync.signOut();
    sharingEnabled = false;
    await db.setSetting('sharing_enabled', 'false');
    lastSyncedAt = null;
    notifyListeners();
  }
}
