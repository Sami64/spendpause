import 'models.dart';

class CategoryLimitStatus {
  const CategoryLimitStatus({
    required this.limit,
    required this.periodKey,
    required this.spentMinor,
  });

  final CategoryLimit limit;
  final String periodKey;
  final int spentMinor;

  int get remainingMinor => limit.limitMinor - spentMinor;

  int projectedRemainingAfter(int purchaseMinor) =>
      remainingMinor - purchaseMinor;

  int projectedOverBy(int purchaseMinor) {
    final after = projectedRemainingAfter(purchaseMinor);
    return after < 0 ? after.abs() : 0;
  }
}

class PeriodReviewSummary {
  const PeriodReviewSummary({
    required this.period,
    required this.periodKey,
    required this.currency,
    required this.beginningBalanceMinor,
    required this.inflowsMinor,
    required this.ordinaryExpensesMinor,
    required this.billsPaidMinor,
    required this.closingBalanceMinor,
    required this.categoryTotalsMinor,
    required this.confirmedCount,
    this.previousPeriodExpensesMinor,
  });

  final BudgetPeriod period;
  final String periodKey;
  final String currency;
  final int? beginningBalanceMinor;
  final int inflowsMinor;
  final int ordinaryExpensesMinor;
  final int billsPaidMinor;
  final int? closingBalanceMinor;
  final Map<String, int> categoryTotalsMinor;
  final int confirmedCount;
  final int? previousPeriodExpensesMinor;

  int get totalOutflowsMinor => ordinaryExpensesMinor + billsPaidMinor;
}

class LedgerEngine {
  static int? _reportedAmount(TransactionRecord tx, String currency) {
    final code = (tx.accountCurrency ?? tx.currency).toUpperCase();
    return code == currency.toUpperCase() ? tx.accountAmountMinor ?? tx.amountMinor : null;
  }

  static String monthKey(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}';

  static DateTime startOfMonth(DateTime dt) => DateTime(dt.year, dt.month, 1);

  static DateTime startOfNextMonth(DateTime dt) =>
      dt.month == 12 ? DateTime(dt.year + 1, 1, 1) : DateTime(dt.year, dt.month + 1, 1);

  static DateTime startOfIsoWeek(DateTime dt) {
    final midnight = DateTime(dt.year, dt.month, dt.day);
    return midnight.subtract(Duration(days: midnight.weekday - 1));
  }

  static String isoWeekKey(DateTime dt) {
    final monday = startOfIsoWeek(dt);
    final thursday = monday.add(const Duration(days: 3));
    final firstJan = DateTime(thursday.year, 1, 1);
    final weekNumber = ((thursday.difference(firstJan).inDays) ~/ 7) + 1;
    return '${thursday.year}-W${weekNumber.toString().padLeft(2, '0')}';
  }

  /// Derives every account's current balance from opening balance + confirmed transactions.
  static Map<String, int> computeAccountBalances({
    required List<AccountRecord> accounts,
    required List<TransactionRecord> transactions,
    DateTime? upToExclusive,
  }) {
    final balances = <String, int>{
      for (final acc in accounts) acc.id: acc.openingBalanceMinor,
    };

    final accountCurrencies = {
      for (final account in accounts) account.id: account.currency.toUpperCase(),
    };
    for (final tx in transactions) {
      if (upToExclusive != null && !tx.occurredAt.isBefore(upToExclusive)) {
        continue;
      }
      final accountCurrency = accountCurrencies[tx.accountId];
      final debit = accountCurrency == null ? null : tx.amountInCurrency(accountCurrency);
      switch (tx.type) {
        case TransactionType.expense:
        case TransactionType.billPayment:
          if (debit != null && balances.containsKey(tx.accountId)) {
            balances[tx.accountId!] = balances[tx.accountId!]! - debit;
          }
          break;
        case TransactionType.income:
        case TransactionType.refund:
          if (debit != null && balances.containsKey(tx.accountId)) {
            balances[tx.accountId!] = balances[tx.accountId!]! + debit;
          }
          break;
        case TransactionType.transfer:
          if (tx.accountId != null && balances.containsKey(tx.accountId)) {
            balances[tx.accountId!] =
                balances[tx.accountId!]! - tx.amountMinor - tx.feeMinor;
          }
          if (tx.toAccountId != null && balances.containsKey(tx.toAccountId)) {
            balances[tx.toAccountId!] =
                balances[tx.toAccountId!]! + tx.amountMinor;
          }
          break;
        case TransactionType.adjustment:
          if (tx.accountId != null && balances.containsKey(tx.accountId)) {
            balances[tx.accountId!] = balances[tx.accountId!]! + tx.amountMinor;
          }
          break;
      }
    }

    return balances;
  }

  /// Sums tracked balances grouped strictly by currency (never mixes currencies).
  static Map<String, int> trackedTotalsByCurrency({
    required List<AccountRecord> accounts,
    required List<TransactionRecord> transactions,
  }) {
    final accountBalances = computeAccountBalances(
      accounts: accounts,
      transactions: transactions,
    );
    final totals = <String, int>{};
    for (final acc in accounts) {
      final code = acc.currency.toUpperCase();
      totals[code] = (totals[code] ?? 0) + (accountBalances[acc.id] ?? 0);
    }
    return totals;
  }

  /// Total logged expenses grouped by currency (used in spending-only mode before balances exist).
  static Map<String, int> confirmedExpensesByCurrency(
    List<TransactionRecord> transactions,
  ) {
    final totals = <String, int>{};
    for (final tx in transactions) {
      if (tx.type == TransactionType.expense ||
          tx.type == TransactionType.billPayment) {
        final code = (tx.accountCurrency ?? tx.currency).toUpperCase();
        totals[code] = (totals[code] ?? 0) + (tx.accountAmountMinor ?? tx.amountMinor);
      } else if (tx.type == TransactionType.transfer && tx.feeMinor > 0) {
        final code = tx.currency.toUpperCase();
        totals[code] = (totals[code] ?? 0) + tx.feeMinor;
      }
    }
    return totals;
  }

  /// Computes total upcoming obligations for a currency.
  static int upcomingBillsTotalMinor({
    required List<BillObligation> obligations,
    required String currency,
  }) {
    final code = currency.toUpperCase();
    var sum = 0;
    for (final bill in obligations) {
      if (bill.status == ObligationStatus.upcoming &&
          bill.currency.toUpperCase() == code) {
        sum += bill.amountMinor;
      }
    }
    return sum;
  }

  /// Computes category limit statuses for the active period (resets to 0 on rollover).
  static List<CategoryLimitStatus> computeCategoryLimits({
    required List<CategoryLimit> limits,
    required List<TransactionRecord> transactions,
    required DateTime now,
  }) {
    final results = <CategoryLimitStatus>[];
    for (final limit in limits) {
      final start = limit.period == BudgetPeriod.monthly
          ? startOfMonth(now)
          : startOfIsoWeek(now);
      final end = limit.period == BudgetPeriod.monthly
          ? startOfNextMonth(now)
          : start.add(const Duration(days: 7));
      final periodKey = limit.period == BudgetPeriod.monthly
          ? monthKey(now)
          : isoWeekKey(now);

      var spent = 0;
      for (final tx in transactions) {
        final amount = _reportedAmount(tx, limit.currency);
        if ((tx.type == TransactionType.expense ||
                tx.type == TransactionType.billPayment) &&
            amount != null &&
            tx.category.trim().toLowerCase() ==
                limit.category.trim().toLowerCase() &&
            !tx.occurredAt.isBefore(start) &&
            tx.occurredAt.isBefore(end)) {
          spent += amount;
        }
      }

      results.add(CategoryLimitStatus(
        limit: limit,
        periodKey: periodKey,
        spentMinor: spent,
      ));
    }
    return results;
  }

  /// Finds an existing confirmed transaction that matches an incoming receipt draft
  /// so SpendPause can offer to attach the receipt without debiting the account twice.
  static TransactionRecord? findDuplicateMatch({
    required ReceiptDraft draft,
    required List<TransactionRecord> transactions,
  }) {
    final draftMerchant = draft.merchant.trim().toLowerCase();
    for (final tx in transactions) {
      if (tx.type != TransactionType.expense &&
          tx.type != TransactionType.billPayment) {
        continue;
      }
      if (tx.sourceHash != null && tx.sourceHash == draft.sourceHash) {
        return tx;
      }
      if (tx.attachedReceiptHashes.contains(draft.sourceHash)) {
        return tx;
      }
      final sameAmount = tx.amountMinor == draft.amountMinor &&
          tx.currency.toUpperCase() == draft.currency.toUpperCase();
      final txMerchant = tx.merchant.trim().toLowerCase();
      final similarMerchant = txMerchant == draftMerchant ||
          txMerchant.contains(draftMerchant) ||
          draftMerchant.contains(txMerchant);
      final withinWindow =
          tx.occurredAt.difference(draft.occurredAt).inHours.abs() <= 48;

      if (sameAmount && similarMerchant && withinWindow) {
        return tx;
      }
    }
    return null;
  }

  /// Weekly or monthly spending review with period rollover:
  /// - Account balances carry forward into the new period.
  /// - Category totals start at zero for each new period.
  static PeriodReviewSummary buildPeriodReview({
    required BudgetPeriod period,
    required DateTime referenceDate,
    required String currency,
    required List<AccountRecord> accounts,
    required List<TransactionRecord> transactions,
  }) {
    final code = currency.toUpperCase();
    final start = period == BudgetPeriod.monthly
        ? startOfMonth(referenceDate)
        : startOfIsoWeek(referenceDate);
    final end = period == BudgetPeriod.monthly
        ? startOfNextMonth(referenceDate)
        : start.add(const Duration(days: 7));
    final periodKey = period == BudgetPeriod.monthly
        ? monthKey(referenceDate)
        : isoWeekKey(referenceDate);

    final matchingAccounts =
        accounts.where((a) => a.currency.toUpperCase() == code).toList();

    int? beginningBalance;
    int? closingBalance;
    if (matchingAccounts.isNotEmpty) {
      final beginMap = computeAccountBalances(
        accounts: matchingAccounts,
        transactions: transactions,
        upToExclusive: start,
      );
      final closeMap = computeAccountBalances(
        accounts: matchingAccounts,
        transactions: transactions,
        upToExclusive: end,
      );
      beginningBalance = beginMap.values.fold<int>(0, (s, v) => s + v);
      closingBalance = closeMap.values.fold<int>(0, (s, v) => s + v);
    }

    var inflows = 0;
    var ordinaryExpenses = 0;
    var billsPaid = 0;
    var count = 0;
    final categoryTotals = <String, int>{};

    for (final tx in transactions) {
      final amount = _reportedAmount(tx, code);
      if (amount == null) continue;
      if (tx.occurredAt.isBefore(start) || !tx.occurredAt.isBefore(end)) {
        continue;
      }
      count += 1;
      switch (tx.type) {
        case TransactionType.income:
        case TransactionType.refund:
          inflows += amount;
          break;
        case TransactionType.expense:
          ordinaryExpenses += amount;
          categoryTotals[tx.category] =
              (categoryTotals[tx.category] ?? 0) + amount;
          break;
        case TransactionType.billPayment:
          billsPaid += amount;
          categoryTotals[tx.category] =
              (categoryTotals[tx.category] ?? 0) + amount;
          break;
        case TransactionType.transfer:
          if (tx.feeMinor > 0) {
            ordinaryExpenses += tx.feeMinor;
            categoryTotals['Transfer Fees'] =
                (categoryTotals['Transfer Fees'] ?? 0) + tx.feeMinor;
          }
          break;
        case TransactionType.adjustment:
          if (amount >= 0) {
            inflows += amount;
          } else {
            ordinaryExpenses += amount.abs();
          }
          break;
      }
    }

    // Prior period comparison only when at least one transaction existed in previous period
    final prevStart = period == BudgetPeriod.monthly
        ? DateTime(start.month == 1 ? start.year - 1 : start.year,
            start.month == 1 ? 12 : start.month - 1, 1)
        : start.subtract(const Duration(days: 7));
    var prevCount = 0;
    var prevExpenses = 0;
    for (final tx in transactions) {
      final amount = _reportedAmount(tx, code);
      if (amount == null) continue;
      if (!tx.occurredAt.isBefore(prevStart) && tx.occurredAt.isBefore(start)) {
        if (tx.type == TransactionType.expense ||
            tx.type == TransactionType.billPayment) {
          prevCount += 1;
          prevExpenses += amount;
        }
      }
    }

    return PeriodReviewSummary(
      period: period,
      periodKey: periodKey,
      currency: code,
      beginningBalanceMinor: beginningBalance,
      inflowsMinor: inflows,
      ordinaryExpensesMinor: ordinaryExpenses,
      billsPaidMinor: billsPaid,
      closingBalanceMinor: closingBalance,
      categoryTotalsMinor: categoryTotals,
      confirmedCount: count,
      previousPeriodExpensesMinor: prevCount > 0 ? prevExpenses : null,
    );
  }

  /// Produces the exact opt-in budget summary document for Firestore sync.
  static Map<String, Object?> buildSyncedBudgetSummary({
    required String ownerUid,
    required bool sharingEnabled,
    required int revision,
    required String primaryCurrency,
    required List<AccountRecord> accounts,
    required List<TransactionRecord> transactions,
    required List<BillObligation> obligations,
    required List<CategoryLimit> limits,
    required DateTime now,
  }) {
    final code = primaryCurrency.toUpperCase();
    if (!sharingEnabled) {
      return {
        'ownerUid': ownerUid,
        'sharingEnabled': false,
        'revision': revision,
        'currency': code,
        'trackedBalanceMinor': null,
        'upcomingBillsTotalMinor': 0,
        'projectedAfterBillsMinor': null,
        'categories': <Map<String, Object?>>[],
        'updatedAt': now.toUtc().toIso8601String(),
      };
    }

    final trackedMap = trackedTotalsByCurrency(
      accounts: accounts,
      transactions: transactions,
    );
    final trackedMinor = trackedMap[code];
    final upcomingMinor = upcomingBillsTotalMinor(
      obligations: obligations,
      currency: code,
    );
    final projectedAfterBills =
        trackedMinor != null ? trackedMinor - upcomingMinor : null;

    final categoryStatuses = computeCategoryLimits(
      limits: limits.where((l) => l.currency.toUpperCase() == code).toList(),
      transactions: transactions,
      now: now,
    ).take(32);

    return {
      'ownerUid': ownerUid,
      'sharingEnabled': true,
      'revision': revision,
      'currency': code,
      'trackedBalanceMinor': trackedMinor,
      'upcomingBillsTotalMinor': upcomingMinor,
      'projectedAfterBillsMinor': projectedAfterBills,
      'categories': categoryStatuses
          .map((s) => {
                'id': s.limit.id,
                'name': s.limit.category,
                'period': s.limit.period.name,
                'periodKey': s.periodKey,
                'spentMinor': s.spentMinor,
                'limitMinor': s.limit.limitMinor,
              })
          .toList(),
      'updatedAt': now.toUtc().toIso8601String(),
    };
  }
}
