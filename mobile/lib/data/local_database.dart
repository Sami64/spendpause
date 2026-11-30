import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../domain/models.dart';

class SpendPauseLocalDatabase {
  SpendPauseLocalDatabase._(this._db);

  final Database _db;

  static Future<SpendPauseLocalDatabase> open({
    String? customPath,
    DatabaseFactory? factory,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final dbPath = customPath ??
        p.join(await dbFactory.getDatabasesPath(), 'spendpause_ledger.db');

    final db = await dbFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 2,
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) {
            await db.execute('ALTER TABLE transactions ADD COLUMN account_amount_minor INTEGER');
            await db.execute('ALTER TABLE transactions ADD COLUMN account_currency TEXT');
            await db.execute('ALTER TABLE transactions ADD COLUMN account_amount_estimated INTEGER NOT NULL DEFAULT 0');
          }
        },
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE accounts (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              type TEXT NOT NULL,
              currency TEXT NOT NULL,
              opening_balance_minor INTEGER NOT NULL,
              created_at TEXT NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE transactions (
              id TEXT PRIMARY KEY,
              type TEXT NOT NULL,
              amount_minor INTEGER NOT NULL,
              currency TEXT NOT NULL,
              merchant TEXT NOT NULL,
              category TEXT NOT NULL,
              occurred_at TEXT NOT NULL,
              account_id TEXT,
              account_amount_minor INTEGER,
              account_currency TEXT,
              account_amount_estimated INTEGER NOT NULL DEFAULT 0,
              to_account_id TEXT,
              fee_minor INTEGER NOT NULL DEFAULT 0,
              obligation_id TEXT,
              inference_source TEXT NOT NULL,
              model_name TEXT,
              source_hash TEXT,
              attached_receipt_hashes TEXT NOT NULL DEFAULT '[]',
              note TEXT
            )
          ''');

          await db.execute('''
            CREATE TABLE receipt_drafts (
              id TEXT PRIMARY KEY,
              merchant TEXT NOT NULL,
              item_summary TEXT NOT NULL DEFAULT '',
              amount_minor INTEGER NOT NULL,
              currency TEXT NOT NULL,
              suggested_category TEXT NOT NULL,
              occurred_at TEXT NOT NULL,
              account_id TEXT,
              inference_source TEXT NOT NULL,
              model_name TEXT,
              source_hash TEXT NOT NULL,
              source_channel TEXT NOT NULL,
              raw_snippet TEXT,
              confidence REAL NOT NULL DEFAULT 1.0,
              status TEXT NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE obligations (
              id TEXT PRIMARY KEY,
              title TEXT NOT NULL,
              amount_minor INTEGER NOT NULL,
              currency TEXT NOT NULL,
              due_date TEXT NOT NULL,
              status TEXT NOT NULL,
              paid_transaction_id TEXT,
              account_id TEXT
            )
          ''');

          await db.execute('''
            CREATE TABLE category_limits (
              id TEXT PRIMARY KEY,
              category TEXT NOT NULL,
              period TEXT NOT NULL,
              limit_minor INTEGER NOT NULL,
              currency TEXT NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE paused_items (
              id TEXT PRIMARY KEY,
              owner_uid TEXT NOT NULL,
              title TEXT NOT NULL,
              merchant TEXT NOT NULL,
              amount_minor INTEGER NOT NULL,
              currency TEXT NOT NULL,
              category TEXT NOT NULL,
              status TEXT NOT NULL,
              source_client TEXT NOT NULL,
              inference_source TEXT NOT NULL,
              model_name TEXT,
              product_url TEXT,
              created_at TEXT NOT NULL,
              remind_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              goal_set_aside_minor INTEGER NOT NULL DEFAULT 0
            )
          ''');

          await db.execute('''
            CREATE TABLE meta_settings (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');
        },
      ),
    );

    return SpendPauseLocalDatabase._(db);
  }

  Future<void> close() => _db.close();

  // --- Meta settings ---

  Future<String?> getSetting(String key) async {
    final rows = await _db.query(
      'meta_settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String;
  }

  Future<void> setSetting(String key, String value) async {
    await _db.insert(
      'meta_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // --- Accounts ---

  Future<List<AccountRecord>> getAccounts() async {
    final rows = await _db.query('accounts', orderBy: 'created_at ASC');
    return rows.map(AccountRecord.fromMap).toList();
  }

  Future<void> upsertAccount(AccountRecord account) async {
    await _db.insert(
      'accounts',
      account.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // --- Transactions ---

  Future<List<TransactionRecord>> getTransactions() async {
    final rows = await _db.query('transactions', orderBy: 'occurred_at DESC');
    return rows.map(_txFromMap).toList();
  }

  Future<void> upsertTransaction(TransactionRecord tx) async {
    await _db.insert(
      'transactions',
      _txToMap(tx),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTransaction(String id) async {
    await _db.delete('transactions', where: 'id = ?', whereArgs: [id]);
  }

  // --- Receipt drafts ---

  Future<List<ReceiptDraft>> getPendingDrafts() async {
    final rows = await _db.query(
      'receipt_drafts',
      where: 'status = ?',
      whereArgs: [DraftStatus.draft.name],
      orderBy: 'occurred_at DESC',
    );
    return rows.map(_draftFromMap).toList();
  }

  Future<void> upsertDraft(ReceiptDraft draft) async {
    await _db.insert(
      'receipt_drafts',
      _draftToMap(draft),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteDraft(String id) async {
    await _db.delete('receipt_drafts', where: 'id = ?', whereArgs: [id]);
  }

  /// Atomically confirms a draft once (idempotent by draft id).
  Future<TransactionRecord?> confirmDraftAtomically({
    required ReceiptDraft draft,
    required TransactionRecord transaction,
  }) async {
    return _db.transaction<TransactionRecord?>((txn) async {
      final existing = await txn.query(
        'receipt_drafts',
        where: 'id = ?',
        whereArgs: [draft.id],
        limit: 1,
      );
      if (existing.isNotEmpty &&
          existing.first['status'] == DraftStatus.confirmed.name) {
        return null; // Idempotent guard: already confirmed
      }

      await txn.insert(
        'transactions',
        _txToMap(transaction),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

      await txn.insert(
        'receipt_drafts',
        _draftToMap(draft.copyWith(status: DraftStatus.confirmed)),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      return transaction;
    });
  }

  /// Attaches a duplicate receipt draft to an existing confirmed transaction
  /// without debiting the account again.
  Future<void> attachDraftToExistingTransaction({
    required ReceiptDraft draft,
    required TransactionRecord existingTx,
  }) async {
    await _db.transaction((txn) async {
      final hashes = <String>{
        ...existingTx.attachedReceiptHashes,
        draft.sourceHash,
      }.toList();

      await txn.update(
        'transactions',
        {'attached_receipt_hashes': jsonEncode(hashes)},
        where: 'id = ?',
        whereArgs: [existingTx.id],
      );

      await txn.insert(
        'receipt_drafts',
        _draftToMap(draft.copyWith(status: DraftStatus.attached)),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  // --- Bills / Obligations ---

  Future<List<BillObligation>> getObligations() async {
    final rows = await _db.query('obligations', orderBy: 'due_date ASC');
    return rows.map(_obligationFromMap).toList();
  }

  Future<void> upsertObligation(BillObligation bill) async {
    await _db.insert(
      'obligations',
      _obligationToMap(bill),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Atomically records the bill debit transaction and marks the obligation paid.
  Future<void> markObligationPaidAtomically({
    required BillObligation bill,
    required TransactionRecord paymentTx,
  }) async {
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'obligations',
        where: 'id = ?',
        whereArgs: [bill.id],
        limit: 1,
      );
      if (rows.isNotEmpty &&
          rows.first['status'] == ObligationStatus.paid.name) {
        return; // Idempotent guard
      }

      await txn.insert(
        'transactions',
        _txToMap(paymentTx),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.insert(
        'obligations',
        _obligationToMap(
          bill.copyWith(
            status: ObligationStatus.paid,
            paidTransactionId: paymentTx.id,
            accountId: paymentTx.accountId,
          ),
        ),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  // --- Category limits ---

  Future<List<CategoryLimit>> getCategoryLimits() async {
    final rows = await _db.query('category_limits', orderBy: 'category ASC');
    return rows
        .map(
          (r) => CategoryLimit(
            id: r['id']! as String,
            category: r['category']! as String,
            period: BudgetPeriod.values.firstWhere(
              (e) => e.name == r['period'],
              orElse: () => BudgetPeriod.monthly,
            ),
            limitMinor: r['limit_minor']! as int,
            currency: (r['currency']! as String).toUpperCase(),
          ),
        )
        .toList();
  }

  Future<void> upsertCategoryLimit(CategoryLimit limit) async {
    await _db.insert(
      'category_limits',
      {
        'id': limit.id,
        'category': limit.category,
        'period': limit.period.name,
        'limit_minor': limit.limitMinor,
        'currency': limit.currency.toUpperCase(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCategoryLimit(String id) async {
    await _db.delete('category_limits', where: 'id = ?', whereArgs: [id]);
  }

  // --- Paused items ---

  Future<List<PausedPurchase>> getPausedItems() async {
    final rows = await _db.query('paused_items', orderBy: 'updated_at DESC');
    return rows.map(_pausedFromMap).toList();
  }

  Future<void> upsertPausedItem(PausedPurchase item, {TransactionRecord? payment}) async {
    await _db.transaction((txn) async {
      await txn.insert(
        'paused_items',
        _pausedToMap(item),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (payment != null) {
        await txn.insert(
          'transactions',
          _txToMap(payment),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  // --- Mappers ---

  static Map<String, Object?> _txToMap(TransactionRecord tx) => {
        'id': tx.id,
        'type': tx.type.name,
        'amount_minor': tx.amountMinor,
        'currency': tx.currency.toUpperCase(),
        'merchant': tx.merchant,
        'category': tx.category,
        'occurred_at': tx.occurredAt.toIso8601String(),
        'account_id': tx.accountId,
        'account_amount_minor': tx.accountAmountMinor,
        'account_currency': tx.accountCurrency,
        'account_amount_estimated': tx.accountAmountEstimated ? 1 : 0,
        'to_account_id': tx.toAccountId,
        'fee_minor': tx.feeMinor,
        'obligation_id': tx.obligationId,
        'inference_source': tx.inferenceSource.wireValue,
        'model_name': tx.modelName,
        'source_hash': tx.sourceHash,
        'attached_receipt_hashes': jsonEncode(tx.attachedReceiptHashes),
        'note': tx.note,
      };

  static TransactionRecord _txFromMap(Map<String, Object?> m) {
    final rawHashes = m['attached_receipt_hashes'] as String? ?? '[]';
    final decoded = (jsonDecode(rawHashes) as List<dynamic>).cast<String>();
    return TransactionRecord(
      id: m['id']! as String,
      type: TransactionType.values.firstWhere(
        (e) => e.name == m['type'],
        orElse: () => TransactionType.expense,
      ),
      amountMinor: m['amount_minor']! as int,
      currency: (m['currency']! as String).toUpperCase(),
      merchant: m['merchant']! as String,
      category: m['category']! as String,
      occurredAt: DateTime.parse(m['occurred_at']! as String),
      accountId: m['account_id'] as String?,
      accountAmountMinor: m['account_amount_minor'] as int?,
      accountCurrency: m['account_currency'] as String?,
      accountAmountEstimated: m['account_amount_estimated'] == 1,
      toAccountId: m['to_account_id'] as String?,
      feeMinor: (m['fee_minor'] as int?) ?? 0,
      obligationId: m['obligation_id'] as String?,
      inferenceSource:
          InferenceSourceWire.fromWire(m['inference_source'] as String?),
      modelName: m['model_name'] as String?,
      sourceHash: m['source_hash'] as String?,
      attachedReceiptHashes: decoded,
      note: m['note'] as String?,
    );
  }

  static Map<String, Object?> _draftToMap(ReceiptDraft d) => {
        'id': d.id,
        'merchant': d.merchant,
        'item_summary': d.itemSummary,
        'amount_minor': d.amountMinor,
        'currency': d.currency.toUpperCase(),
        'suggested_category': d.suggestedCategory,
        'occurred_at': d.occurredAt.toIso8601String(),
        'account_id': d.accountId,
        'inference_source': d.inferenceSource.wireValue,
        'model_name': d.modelName,
        'source_hash': d.sourceHash,
        'source_channel': d.sourceChannel,
        'raw_snippet': d.rawSnippet,
        'confidence': d.confidence,
        'status': d.status.name,
      };

  static ReceiptDraft _draftFromMap(Map<String, Object?> m) => ReceiptDraft(
        id: m['id']! as String,
        merchant: m['merchant']! as String,
        itemSummary: (m['item_summary'] as String?) ?? '',
        amountMinor: m['amount_minor']! as int,
        currency: (m['currency']! as String).toUpperCase(),
        suggestedCategory: m['suggested_category']! as String,
        occurredAt: DateTime.parse(m['occurred_at']! as String),
        accountId: m['account_id'] as String?,
        inferenceSource:
            InferenceSourceWire.fromWire(m['inference_source'] as String?),
        modelName: m['model_name'] as String?,
        sourceHash: m['source_hash']! as String,
        sourceChannel: m['source_channel']! as String,
        rawSnippet: m['raw_snippet'] as String?,
        confidence: (m['confidence'] as num?)?.toDouble() ?? 1.0,
        status: DraftStatus.values.firstWhere(
          (e) => e.name == m['status'],
          orElse: () => DraftStatus.draft,
        ),
      );

  static Map<String, Object?> _obligationToMap(BillObligation b) => {
        'id': b.id,
        'title': b.title,
        'amount_minor': b.amountMinor,
        'currency': b.currency.toUpperCase(),
        'due_date': b.dueDate.toIso8601String(),
        'status': b.status.name,
        'paid_transaction_id': b.paidTransactionId,
        'account_id': b.accountId,
      };

  static BillObligation _obligationFromMap(Map<String, Object?> m) =>
      BillObligation(
        id: m['id']! as String,
        title: m['title']! as String,
        amountMinor: m['amount_minor']! as int,
        currency: (m['currency']! as String).toUpperCase(),
        dueDate: DateTime.parse(m['due_date']! as String),
        status: ObligationStatus.values.firstWhere(
          (e) => e.name == m['status'],
          orElse: () => ObligationStatus.upcoming,
        ),
        paidTransactionId: m['paid_transaction_id'] as String?,
        accountId: m['account_id'] as String?,
      );

  static Map<String, Object?> _pausedToMap(PausedPurchase item) => {
        'id': item.id,
        'owner_uid': item.ownerUid,
        'title': item.title,
        'merchant': item.merchant,
        'amount_minor': item.amountMinor,
        'currency': item.currency.toUpperCase(),
        'category': item.category,
        'status': item.status.name,
        'source_client': item.sourceClient,
        'inference_source': item.inferenceSource.wireValue,
        'model_name': item.modelName,
        'product_url': item.productUrl,
        'created_at': item.createdAt.toIso8601String(),
        'remind_at': item.remindAt.toIso8601String(),
        'updated_at': item.updatedAt.toIso8601String(),
        'goal_set_aside_minor': item.goalSetAsideMinor,
      };

  static PausedPurchase _pausedFromMap(Map<String, Object?> m) =>
      PausedPurchase(
        id: m['id']! as String,
        ownerUid: m['owner_uid']! as String,
        title: m['title']! as String,
        merchant: m['merchant']! as String,
        amountMinor: m['amount_minor']! as int,
        currency: (m['currency']! as String).toUpperCase(),
        category: m['category']! as String,
        status: PausedItemStatus.values.firstWhere(
          (e) => e.name == m['status'],
          orElse: () => PausedItemStatus.waiting,
        ),
        sourceClient: m['source_client']! as String,
        inferenceSource:
            InferenceSourceWire.fromWire(m['inference_source'] as String?),
        modelName: m['model_name'] as String?,
        productUrl: m['product_url'] as String?,
        createdAt: DateTime.parse(m['created_at']! as String),
        remindAt: DateTime.parse(m['remind_at']! as String),
        updatedAt: DateTime.parse(m['updated_at']! as String),
        goalSetAsideMinor: (m['goal_set_aside_minor'] as int?) ?? 0,
      );
}
