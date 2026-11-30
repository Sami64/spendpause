enum SpendAppearance { system, light, dark }

enum AccountType { bank, momo, cash }

enum TransactionType { expense, income, refund, transfer, billPayment, adjustment }

enum InferenceSource { onDevice, inCloud, manual, onlineSearch, photoOcr, cloudAi }

enum BudgetPeriod { weekly, monthly }

enum ObligationStatus { upcoming, paid }

enum PausedItemStatus { waiting, bought, dismissed }

enum DraftStatus { draft, confirmed, attached, discarded }

extension InferenceSourceWire on InferenceSource {
  String get wireValue => switch (this) {
        InferenceSource.onDevice => 'ON_DEVICE',
        InferenceSource.inCloud => 'IN_CLOUD',
        InferenceSource.cloudAi => 'CLOUD_AI',
        InferenceSource.manual => 'MANUAL',
        InferenceSource.onlineSearch => 'ONLINE_SEARCH',
        InferenceSource.photoOcr => 'PHOTO_OCR',
      };

  String get receiptBadgeLabel => switch (this) {
        InferenceSource.onDevice => 'Processed on this device',
        InferenceSource.manual => 'Entered manually',
        InferenceSource.photoOcr => 'Read from photo',
        InferenceSource.inCloud => 'Cloud fallback',
        InferenceSource.cloudAi => 'Cloud AI',
        InferenceSource.onlineSearch => 'Online search',
      };

  String get purchaseCheckBadgeLabel => switch (this) {
        InferenceSource.onDevice => 'On-device AI',
        InferenceSource.inCloud => 'Cloud fallback',
        InferenceSource.cloudAi => 'Cloud AI',
        InferenceSource.manual => 'Entered manually',
        InferenceSource.photoOcr => 'Read from photo',
        InferenceSource.onlineSearch => 'Online search',
      };

  static InferenceSource fromWire(String? raw) => switch (raw?.toUpperCase()) {
        'ON_DEVICE' => InferenceSource.onDevice,
        'IN_CLOUD' => InferenceSource.inCloud,
        'CLOUD_AI' => InferenceSource.cloudAi,
        'ONLINE_SEARCH' => InferenceSource.onlineSearch,
        'PHOTO_OCR' => InferenceSource.photoOcr,
        _ => InferenceSource.manual,
      };
}

class AccountRecord {
  const AccountRecord({
    required this.id,
    required this.name,
    required this.type,
    required this.currency,
    required this.openingBalanceMinor,
    required this.createdAt,
  });

  final String id;
  final String name;
  final AccountType type;
  final String currency;
  final int openingBalanceMinor;
  final DateTime createdAt;

  AccountRecord copyWith({
    String? name,
    AccountType? type,
    String? currency,
    int? openingBalanceMinor,
  }) {
    return AccountRecord(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      currency: currency ?? this.currency,
      openingBalanceMinor: openingBalanceMinor ?? this.openingBalanceMinor,
      createdAt: createdAt,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'type': type.name,
        'currency': currency.toUpperCase(),
        'opening_balance_minor': openingBalanceMinor,
        'created_at': createdAt.toIso8601String(),
      };

  factory AccountRecord.fromMap(Map<String, Object?> map) => AccountRecord(
        id: map['id']! as String,
        name: map['name']! as String,
        type: AccountType.values.firstWhere(
          (e) => e.name == map['type'],
          orElse: () => AccountType.bank,
        ),
        currency: (map['currency']! as String).toUpperCase(),
        openingBalanceMinor: map['opening_balance_minor']! as int,
        createdAt: DateTime.parse(map['created_at']! as String),
      );
}

class TransactionRecord {
  const TransactionRecord({
    required this.id,
    required this.type,
    required this.amountMinor,
    required this.currency,
    required this.merchant,
    required this.category,
    required this.occurredAt,
    this.accountId,
    this.accountAmountMinor,
    this.accountCurrency,
    this.accountAmountEstimated = false,
    this.toAccountId,
    this.feeMinor = 0,
    this.obligationId,
    this.inferenceSource = InferenceSource.manual,
    this.modelName,
    this.sourceHash,
    this.attachedReceiptHashes = const [],
    this.note,
  });

  final String id;
  final TransactionType type;
  final int amountMinor; // Signed only for adjustment; non-negative for all others
  final String currency;
  final String merchant;
  final String category;
  final DateTime occurredAt;
  final String? accountId;
  final int? accountAmountMinor;
  final String? accountCurrency;
  final bool accountAmountEstimated;
  final String? toAccountId;
  final int feeMinor;
  final String? obligationId;
  final InferenceSource inferenceSource;
  final String? modelName;
  final String? sourceHash;
  final List<String> attachedReceiptHashes;
  final String? note;

  int? amountInCurrency(String code) {
    final target = code.toUpperCase();
    if (currency.toUpperCase() == target) return amountMinor;
    return accountCurrency?.toUpperCase() == target ? accountAmountMinor : null;
  }

  TransactionRecord copyWith({
    TransactionType? type,
    int? amountMinor,
    String? currency,
    String? merchant,
    String? category,
    DateTime? occurredAt,
    String? accountId,
    int? accountAmountMinor,
    String? accountCurrency,
    bool? accountAmountEstimated,
    String? toAccountId,
    int? feeMinor,
    String? obligationId,
    InferenceSource? inferenceSource,
    String? modelName,
    String? sourceHash,
    List<String>? attachedReceiptHashes,
    String? note,
  }) {
    return TransactionRecord(
      id: id,
      type: type ?? this.type,
      amountMinor: amountMinor ?? this.amountMinor,
      currency: currency ?? this.currency,
      merchant: merchant ?? this.merchant,
      category: category ?? this.category,
      occurredAt: occurredAt ?? this.occurredAt,
      accountId: accountId ?? this.accountId,
      accountAmountMinor: accountAmountMinor ?? this.accountAmountMinor,
      accountCurrency: accountCurrency ?? this.accountCurrency,
      accountAmountEstimated: accountAmountEstimated ?? this.accountAmountEstimated,
      toAccountId: toAccountId ?? this.toAccountId,
      feeMinor: feeMinor ?? this.feeMinor,
      obligationId: obligationId ?? this.obligationId,
      inferenceSource: inferenceSource ?? this.inferenceSource,
      modelName: modelName ?? this.modelName,
      sourceHash: sourceHash ?? this.sourceHash,
      attachedReceiptHashes: attachedReceiptHashes ?? this.attachedReceiptHashes,
      note: note ?? this.note,
    );
  }
}

class ReceiptDraft {
  const ReceiptDraft({
    required this.id,
    required this.merchant,
    required this.amountMinor,
    required this.currency,
    required this.suggestedCategory,
    required this.occurredAt,
    required this.inferenceSource,
    required this.sourceHash,
    required this.sourceChannel,
    this.itemSummary = '',
    this.accountId,
    this.modelName,
    this.rawSnippet,
    this.confidence = 1.0,
    this.status = DraftStatus.draft,
    this.errorMessage,
  });

  final String id;
  final String merchant;
  final String itemSummary;
  final int amountMinor;
  final String currency;
  final String suggestedCategory;
  final DateTime occurredAt;
  final String? accountId;
  final InferenceSource inferenceSource;
  final String? modelName;
  final String sourceHash;
  final String sourceChannel; // camera | sms | email | share | manual
  final String? rawSnippet;
  final double confidence;
  final DraftStatus status;
  final String? errorMessage;

  String get inferenceLabel {
    final source = inferenceSource == InferenceSource.onDevice
        ? 'On-device AI'
        : inferenceSource.receiptBadgeLabel;
    if (modelName == null || modelName!.isEmpty) return source;
    final model = switch (modelName) {
      'apple-foundation-models-system-language-model' => 'Apple Foundation Models',
      'apple-vision-ocr' => 'Apple Vision OCR',
      'gemini-nano-4-preview' => 'Gemini Nano 4 Preview',
      'gemini-nano-4-fast-preview' => 'Gemini Nano 4 Fast Preview',
      'gemini-nano-stable' => 'Gemini Nano',
      _ => modelName,
    };
    return '$source · $model';
  }

  ReceiptDraft copyWith({
    String? merchant,
    String? itemSummary,
    int? amountMinor,
    String? currency,
    String? suggestedCategory,
    DateTime? occurredAt,
    String? accountId,
    InferenceSource? inferenceSource,
    String? modelName,
    DraftStatus? status,
    String? errorMessage,
  }) {
    return ReceiptDraft(
      id: id,
      merchant: merchant ?? this.merchant,
      itemSummary: itemSummary ?? this.itemSummary,
      amountMinor: amountMinor ?? this.amountMinor,
      currency: currency ?? this.currency,
      suggestedCategory: suggestedCategory ?? this.suggestedCategory,
      occurredAt: occurredAt ?? this.occurredAt,
      accountId: accountId ?? this.accountId,
      inferenceSource: inferenceSource ?? this.inferenceSource,
      modelName: modelName ?? this.modelName,
      sourceHash: sourceHash,
      sourceChannel: sourceChannel,
      rawSnippet: rawSnippet,
      confidence: confidence,
      status: status ?? this.status,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class BillObligation {
  const BillObligation({
    required this.id,
    required this.title,
    required this.amountMinor,
    required this.currency,
    required this.dueDate,
    this.status = ObligationStatus.upcoming,
    this.paidTransactionId,
    this.accountId,
  });

  final String id;
  final String title;
  final int amountMinor;
  final String currency;
  final DateTime dueDate;
  final ObligationStatus status;
  final String? paidTransactionId;
  final String? accountId;

  BillObligation copyWith({
    String? title,
    int? amountMinor,
    String? currency,
    DateTime? dueDate,
    ObligationStatus? status,
    String? paidTransactionId,
    String? accountId,
  }) {
    return BillObligation(
      id: id,
      title: title ?? this.title,
      amountMinor: amountMinor ?? this.amountMinor,
      currency: currency ?? this.currency,
      dueDate: dueDate ?? this.dueDate,
      status: status ?? this.status,
      paidTransactionId: paidTransactionId ?? this.paidTransactionId,
      accountId: accountId ?? this.accountId,
    );
  }
}

class CategoryLimit {
  const CategoryLimit({
    required this.id,
    required this.category,
    required this.period,
    required this.limitMinor,
    required this.currency,
  });

  final String id;
  final String category;
  final BudgetPeriod period;
  final int limitMinor;
  final String currency;
}

class PausedPurchase {
  const PausedPurchase({
    required this.id,
    required this.ownerUid,
    required this.title,
    required this.merchant,
    required this.amountMinor,
    required this.currency,
    required this.category,
    required this.status,
    required this.sourceClient,
    required this.inferenceSource,
    required this.createdAt,
    required this.remindAt,
    required this.updatedAt,
    this.modelName,
    this.productUrl,
    this.goalSetAsideMinor = 0,
  });

  final String id;
  final String ownerUid;
  final String title;
  final String merchant;
  final int amountMinor;
  final String currency;
  final String category;
  final PausedItemStatus status;
  final String sourceClient; // mobile | chrome
  final InferenceSource inferenceSource;
  final String? modelName;
  final String? productUrl;
  final DateTime createdAt;
  final DateTime remindAt;
  final DateTime updatedAt;
  final int goalSetAsideMinor;

  PausedPurchase copyWith({
    String? ownerUid,
    PausedItemStatus? status,
    DateTime? updatedAt,
    int? goalSetAsideMinor,
  }) {
    return PausedPurchase(
      id: id,
      ownerUid: ownerUid ?? this.ownerUid,
      title: title,
      merchant: merchant,
      amountMinor: amountMinor,
      currency: currency,
      category: category,
      status: status ?? this.status,
      sourceClient: sourceClient,
      inferenceSource: inferenceSource,
      modelName: modelName,
      productUrl: productUrl,
      createdAt: createdAt,
      remindAt: remindAt,
      updatedAt: updatedAt ?? this.updatedAt,
      goalSetAsideMinor: goalSetAsideMinor ?? this.goalSetAsideMinor,
    );
  }

  Map<String, Object?> toFirestoreMap() => {
        'id': id,
        'ownerUid': ownerUid,
        'title': title.length > 160 ? title.substring(0, 160) : title,
        'merchant': merchant.length > 80 ? merchant.substring(0, 80) : merchant,
        'amountMinor': amountMinor,
        'currency': currency.toUpperCase(),
        'category': category.length > 60 ? category.substring(0, 60) : category,
        'status': status.name,
        'sourceClient': sourceClient,
        'inferenceSource': inferenceSource.wireValue,
        'modelName': modelName,
        'productUrl': productUrl,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'remindAt': remindAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory PausedPurchase.fromFirestoreMap(Map<String, dynamic> data) =>
      PausedPurchase(
        id: data['id'] as String,
        ownerUid: data['ownerUid'] as String,
        title: data['title'] as String,
        merchant: data['merchant'] as String,
        amountMinor: (data['amountMinor'] as num).toInt(),
        currency: (data['currency'] as String).toUpperCase(),
        category: data['category'] as String,
        status: PausedItemStatus.values.firstWhere(
          (e) => e.name == data['status'],
          orElse: () => PausedItemStatus.waiting,
        ),
        sourceClient: (data['sourceClient'] as String?) ?? 'chrome',
        inferenceSource:
            InferenceSourceWire.fromWire(data['inferenceSource'] as String?),
        modelName: data['modelName'] as String?,
        productUrl: data['productUrl'] as String?,
        createdAt: DateTime.parse(data['createdAt'] as String),
        remindAt: DateTime.parse(data['remindAt'] as String),
        updatedAt: DateTime.parse(data['updatedAt'] as String),
      );
}

class PurchaseCheckResult {
  const PurchaseCheckResult({
    required this.productTitle,
    required this.merchantName,
    required this.amountMinor,
    required this.currency,
    required this.suggestedCategory,
    required this.inferenceSource,
    this.modelName,
    this.fallbackReason,
    this.confidence = 0.85,
    this.needsManualTotal = false,
    this.errorMessage,
    this.extractedText,
  });

  final String productTitle;
  final String merchantName;
  final int? amountMinor;
  final String currency;
  final String suggestedCategory;
  final InferenceSource inferenceSource;
  final String? modelName;
  final String? fallbackReason;
  final double confidence;
  final bool needsManualTotal;
  final String? errorMessage;
  final String? extractedText;
}

class SearchSourceLink {
  const SearchSourceLink({required this.title, required this.uri});

  final String title;
  final String uri;
}

class OnlineAlternativesResult {
  const OnlineAlternativesResult({
    required this.query,
    required this.summaryText,
    required this.sources,
    this.searchSuggestionsHtml,
    this.modelName = 'gemini-3.5-flash-lite',
    this.errorMessage,
  });

  final String query;
  final String summaryText;
  final List<SearchSourceLink> sources;
  final String? searchSuggestionsHtml;
  final String modelName;
  final String? errorMessage;
}
