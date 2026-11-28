import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/services.dart';

import '../domain/models.dart';
import '../domain/sanitizer.dart';

enum LocalModelStatus { ready, downloadable, downloading, unavailable, systemManaged, unknown }

class NativeAiDiagnostics {
  const NativeAiDiagnostics({
    required this.platform,
    required this.localModelAvailable,
    required this.localModelDescription,
    required this.appCheckReady,
    this.modelStatus,
    this.downloadProgress,
  });

  final String platform;
  final bool localModelAvailable;
  final String localModelDescription;
  final bool appCheckReady;
  final LocalModelStatus? modelStatus;
  final double? downloadProgress;

  LocalModelStatus get status => modelStatus ??
      (localModelAvailable ? LocalModelStatus.ready : LocalModelStatus.unavailable);
}

abstract class SpendPauseAiGateway {
  Future<NativeAiDiagnostics> getDiagnostics();
  Future<void> downloadLocalModel();

  /// Local-only interpretation for private receipts, SMS, MoMo, or email text.
  /// NEVER sends private receipt text or images to the cloud.
  Future<ReceiptDraft> interpretPrivateReceipt({
    required String sourceChannel,
    String? rawText,
    String? imagePath,
    String fallbackCurrency = 'GHS',
  });

  /// Hybrid purchase check: prefers on-device inference; allows cloud fallback
  /// ONLY when [allowCloudFallback] is true AND no raw image is sent to cloud
  /// (only the allowlisted sanitized purchase description).
  Future<PurchaseCheckResult> checkPurchase({
    required String merchantName,
    required String productTitle,
    required String visibleSummaryText,
    required bool allowCloudFallback,
    String currency = 'GHS',
    int? totalMinor,
    String? imagePath,
  });

  /// Separate Firebase cloud Gemini request with Google Search grounding.
  Future<OnlineAlternativesResult> findCheaperOptions({
    required String productTitle,
    required String currency,
    required int currentAmountMinor,
  });

  /// Checks if the native host received shared text/image content via OS Share sheet.
  Future<({String? text, String? imagePath})?> consumePendingSharedContent();
}

class NativeSpendPauseAiGateway implements SpendPauseAiGateway {
  NativeSpendPauseAiGateway({
    MethodChannel? channel,
    this.enableFlutterCloudGrounding = true,
  }) : _channel = channel ?? const MethodChannel('com.spendpause.app/ai_logic');

  final MethodChannel _channel;
  final bool enableFlutterCloudGrounding;

  static const String cloudModelName = 'gemini-3.5-flash-lite';

  static String computeSourceHash(String raw) {
    final normalized = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    return sha256.convert(utf8.encode(normalized)).toString().substring(0, 24);
  }

  @override
  Future<NativeAiDiagnostics> getDiagnostics() async {
    try {
      final res = await _channel
          .invokeMapMethod<String, dynamic>('getDiagnostics')
          .timeout(const Duration(seconds: 8));
      if (res != null) {
        return NativeAiDiagnostics(
          platform: (res['platform'] as String?) ?? 'native',
          localModelAvailable: (res['localModelAvailable'] as bool?) ?? false,
          localModelDescription:
              (res['localModelDescription'] as String?) ?? 'Unavailable',
          appCheckReady: (res['appCheckReady'] as bool?) ?? false,
          modelStatus: switch (res['localModelStatus']) {
            'ready' => LocalModelStatus.ready,
            'downloadable' => LocalModelStatus.downloadable,
            'downloading' => LocalModelStatus.downloading,
            'unavailable' => LocalModelStatus.unavailable,
            'unknown' => LocalModelStatus.unknown,
            _ when res['platform'] == 'ios' && res['localModelAvailable'] != true =>
              LocalModelStatus.systemManaged,
            _ => null,
          },
          downloadProgress: (res['downloadProgress'] as num?)?.toDouble(),
        );
      }
    } catch (_) {
      // Fallback for test / unsupported desktop host
    }
    return const NativeAiDiagnostics(
      platform: 'flutter-host',
      modelStatus: LocalModelStatus.unknown,
      localModelAvailable: false,
      localModelDescription: 'This device can’t run the local model.',
      appCheckReady: false,
    );
  }

  @override
  Future<void> downloadLocalModel() =>
      _channel.invokeMethod<void>('downloadLocalModel');


  @override
  Future<ReceiptDraft> interpretPrivateReceipt({
    required String sourceChannel,
    String? rawText,
    String? imagePath,
    String fallbackCurrency = 'GHS',
  }) async {
    final hashInput = '${rawText ?? ''}|${imagePath ?? ''}|$sourceChannel';
    final sourceHash = computeSourceHash(
      hashInput.isEmpty ? DateTime.now().toIso8601String() : hashInput,
    );

    try {
      final nativeRes = await _channel.invokeMapMethod<String, dynamic>(
        'interpretPrivateReceiptLocalOnly',
        {
          'rawText': rawText,
          'imagePath': imagePath,
          'fallbackCurrency': fallbackCurrency,
        },
      );

      if (nativeRes != null) {
        final rawSource = (nativeRes['inferenceSource'] as String?)?.toUpperCase();
        // Private receipts MUST ONLY be labelled Processed on this device if SDK verified ON_DEVICE
        final verifiedLocal = rawSource == 'ON_DEVICE';
        final extractedText = (nativeRes['extractedText'] as String?)?.trim();
        final textToParse = (extractedText != null && extractedText.isNotEmpty)
            ? extractedText
            : rawText;
        final deterministicParsed = textToParse != null
            ? extractAmountFromReceiptText(
                textToParse,
                fallbackCurrency: fallbackCurrency,
              )
            : null;

        final nativeAmount = (nativeRes['amountMinor'] as num?)?.toInt();
        final amount = (nativeAmount != null && nativeAmount > 0)
            ? nativeAmount
            : (deterministicParsed?.amountMinor ?? 0);

        final nativeMerchant = (nativeRes['merchant'] as String?)?.trim();
        final hasNativeMerchant = nativeMerchant != null &&
            nativeMerchant.isNotEmpty &&
            nativeMerchant != 'Receipt' &&
            nativeMerchant != 'Receipt entry' &&
            nativeMerchant != 'Manual entry';
        final merchant = hasNativeMerchant
            ? nativeMerchant
            : _extractMerchantHint(textToParse);

        final nativeCategory = (nativeRes['suggestedCategory'] as String?)?.trim();
        final category = (nativeCategory != null &&
                nativeCategory.isNotEmpty &&
                nativeCategory != 'Other')
            ? nativeCategory
            : _guessCategory(textToParse ?? '');

        final nativeCurrency = (nativeRes['currency'] as String?)?.trim().toUpperCase();
        final currency = (nativeCurrency != null && nativeCurrency.length == 3)
            ? nativeCurrency
            : (deterministicParsed?.currency ?? fallbackCurrency);

        final hasImage = imagePath != null && imagePath.isNotEmpty;
        final isReceiptFlag = nativeRes['isReceipt'] as bool?;
        final hasReadableText = textToParse != null && textToParse.trim().isNotEmpty;

        String? errorMessage;
        var finalMerchant = merchant;
        String? displaySnippet;

        if (hasImage && !hasReadableText) {
          errorMessage =
              'No readable text found in this image. Please upload a clear receipt or alert screenshot, or enter the details manually.';
          finalMerchant = '';
          displaySnippet = null;
        } else if ((hasImage || sourceChannel == 'share') &&
            amount <= 0 &&
            (isReceiptFlag == false ||
                !looksLikeReceiptOrTransaction(textToParse ?? ''))) {
          errorMessage = hasImage
              ? 'This screenshot does not look like a receipt or payment alert. Please upload a receipt/alert screenshot or enter the transaction manually.'
              : 'This shared content does not look like a receipt or payment alert. Share a clear receipt/alert screenshot or enter the transaction manually.';
          finalMerchant = '';
          displaySnippet = null;
        } else {
          if (hasImage && amount <= 0) {
            errorMessage =
                'Could not detect a transaction amount from this screenshot. Review the extracted text and enter the amount manually.';
          } else if (!hasImage && !hasReadableText) {
            errorMessage = 'Paste receipt/alert text or import a screenshot first.';
          }
          final nativeSummary = (nativeRes['essentialSummary'] as String?)?.trim();
          final shouldSummarize =
              hasImage || (sourceChannel == 'share' && (textToParse?.contains('\n') ?? false));
          displaySnippet = (nativeSummary != null && nativeSummary.isNotEmpty)
              ? nativeSummary
              : (shouldSummarize
                  ? summarizeEssentialReceiptText(
                      rawOcrText: textToParse,
                      merchant: finalMerchant,
                      amountMinor: amount,
                      currency: currency,
                    )
                  : textToParse);
        }

        final statusNote = (nativeRes['statusNote'] as String?)?.trim();
        return ReceiptDraft(
          id: 'draft_${DateTime.now().microsecondsSinceEpoch}',
          merchant: finalMerchant,
          itemSummary: statusNote ?? (nativeRes['itemSummary'] as String?) ?? '',
          amountMinor: amount,
          currency: currency,
          suggestedCategory: category,
          occurredAt: DateTime.now(),
          inferenceSource:
              verifiedLocal ? InferenceSource.onDevice : InferenceSource.manual,
          modelName: verifiedLocal ? (nativeRes['modelName'] as String?) : null,
          sourceHash: sourceHash,
          sourceChannel: sourceChannel,
          rawSnippet: displaySnippet,
          confidence: (nativeRes['confidence'] as num?)?.toDouble() ??
              (deterministicParsed != null ? 0.65 : 0.0),
          errorMessage: errorMessage,
        );
      }
    } catch (_) {
      // Fall through to honest manual draft extraction without claiming on-device AI
    }

    final hasImage = imagePath != null && imagePath.isNotEmpty;
    if (hasImage && (rawText == null || rawText.trim().isEmpty)) {
      return ReceiptDraft(
        id: 'draft_${DateTime.now().microsecondsSinceEpoch}',
        merchant: '',
        itemSummary: '',
        amountMinor: 0,
        currency: fallbackCurrency,
        suggestedCategory: 'Other',
        occurredAt: DateTime.now(),
        inferenceSource: InferenceSource.manual,
        modelName: null,
        sourceHash: sourceHash,
        sourceChannel: sourceChannel,
        rawSnippet: null,
        confidence: 0.0,
        errorMessage:
            'Could not read this image on-device. Please try another receipt screenshot or enter the transaction manually.',
      );
    }

    // Deterministic pre-fill for manual review (labelled "Entered manually", NEVER "Processed on this device")
    final parsed = rawText != null
        ? extractAmountFromReceiptText(rawText, fallbackCurrency: fallbackCurrency)
        : null;
    final guessMerchant = _extractMerchantHint(rawText);
    return ReceiptDraft(
      id: 'draft_${DateTime.now().microsecondsSinceEpoch}',
      merchant: guessMerchant,
      itemSummary: '',
      amountMinor: parsed?.amountMinor ?? 0,
      currency: parsed?.currency ?? fallbackCurrency,
      suggestedCategory: _guessCategory(rawText ?? ''),
      occurredAt: DateTime.now(),
      inferenceSource: InferenceSource.manual,
      modelName: null,
      sourceHash: sourceHash,
      sourceChannel: sourceChannel,
      rawSnippet: rawText,
      confidence: parsed != null ? 0.5 : 0.0,
      errorMessage: (rawText == null || rawText.trim().isEmpty)
          ? 'Paste receipt/alert text or import a screenshot first.'
          : null,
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
  }) async {
    final sanitized = PurchaseSanitizer.sanitize(
      merchantName: merchantName,
      productTitle: productTitle,
      visibleSummaryText: visibleSummaryText,
      currency: currency,
      totalMinor: totalMinor,
    );

    // Private images are NEVER sent to cloud; force local-only if an imagePath is provided.
    final effectiveAllowCloud = allowCloudFallback && (imagePath == null || imagePath.isEmpty);

    try {
      final nativeRes = await _channel.invokeMapMethod<String, dynamic>(
        'checkPurchaseHybrid',
        {
          ...sanitized.toAllowlistedMap(),
          'imagePath': imagePath,
          'allowCloudFallback': effectiveAllowCloud,
        },
      );

      if (nativeRes != null) {
        final source = InferenceSourceWire.fromWire(
          nativeRes['inferenceSource'] as String?,
        );
        final extractedText = (nativeRes['extractedText'] as String?)?.trim();
        final summaryForFallback =
            (extractedText != null && extractedText.isNotEmpty)
                ? extractedText
                : sanitized.visibleSummaryText;
        final parsedFromSummary = extractAmountFromReceiptText(
          summaryForFallback,
          fallbackCurrency: sanitized.currency,
        );
        final nativeAmount = (nativeRes['amountMinor'] as num?)?.toInt();
        final amount = nativeAmount ??
            sanitized.totalMinor ??
            parsedFromSummary?.amountMinor;
        final resCurrency =
            (nativeRes['currency'] as String?)?.toUpperCase() ??
                parsedFromSummary?.currency ??
                sanitized.currency;
        final rawTitle = (nativeRes['productTitle'] as String?)?.trim();
        final productTitle = (rawTitle != null &&
                rawTitle.isNotEmpty &&
                rawTitle != 'Purchase check')
            ? rawTitle
            : (extractedText != null && extractedText.isNotEmpty
                ? _extractMerchantHint(extractedText)
                : sanitized.productTitle);
        final rawCat = (nativeRes['suggestedCategory'] as String?)?.trim();
        final category = (rawCat != null && rawCat.isNotEmpty && rawCat != 'Other')
            ? rawCat
            : _guessCategory('$productTitle $summaryForFallback');
        final hasImage = imagePath != null && imagePath.isNotEmpty;
        String? errorMessage;
        if (hasImage && (extractedText == null || extractedText.isEmpty)) {
          errorMessage =
              'No readable text found in this image. Please upload a clear checkout screenshot or enter the total manually.';
        } else if (hasImage &&
            amount == null &&
            !looksLikeReceiptOrTransaction(extractedText ?? '')) {
          errorMessage =
              'This image does not look like a checkout screen or price tag. Enter the product and total manually.';
        } else if (hasImage && amount == null) {
          errorMessage =
              'Could not detect a price from this screenshot. Enter the exact total above to preview budget impact.';
        }
        return PurchaseCheckResult(
          productTitle: productTitle,
          merchantName: (nativeRes['merchantName'] as String?) ?? sanitized.merchantName,
          amountMinor: amount,
          currency: resCurrency,
          suggestedCategory: category,
          inferenceSource: source,
          modelName: nativeRes['modelName'] as String?,
          confidence: (nativeRes['confidence'] as num?)?.toDouble() ?? 0.85,
          needsManualTotal: amount == null,
          extractedText: extractedText,
          errorMessage: errorMessage,
        );
      }
    } catch (_) {
      // Native channel unavailable (e.g. unit test / host without native adapter)
    }

    // If cloud fallback is opted in and payload is sanitized text-only, try Firebase AI Logic Dart SDK
    if (effectiveAllowCloud && enableFlutterCloudGrounding) {
      try {
        final ai = FirebaseAI.googleAI();
        final model = ai.generativeModel(
          model: cloudModelName,
          generationConfig: GenerationConfig(
            temperature: 0.1,
            maxOutputTokens: 256,
            responseMimeType: 'application/json',
          ),
        );
        final prompt =
            'Return JSON with keys productTitle, merchantName, amountMinor (integer minor units or null), currency (3-letter ISO), suggestedCategory (Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other), confidence (0..1).\n'
            'Merchant: ${sanitized.merchantName}\n'
            'Product: ${sanitized.productTitle}\n'
            'Currency: ${sanitized.currency}\n'
            'Summary:\n${sanitized.visibleSummaryText}';
        final response = await model.generateContent([Content.text(prompt)]);
        final text = response.text ?? '';
        final decoded = _tryDecodeJson(text);
        if (decoded != null) {
          final parsedAmount = (decoded['amountMinor'] as num?)?.toInt() ?? sanitized.totalMinor;
          return PurchaseCheckResult(
            productTitle: (decoded['productTitle'] as String?) ?? sanitized.productTitle,
            merchantName: (decoded['merchantName'] as String?) ?? sanitized.merchantName,
            amountMinor: parsedAmount,
            currency: ((decoded['currency'] as String?) ?? sanitized.currency).toUpperCase(),
            suggestedCategory: (decoded['suggestedCategory'] as String?) ?? 'Shopping',
            inferenceSource: InferenceSource.inCloud,
            modelName: cloudModelName,
            confidence: (decoded['confidence'] as num?)?.toDouble() ?? 0.85,
            needsManualTotal: parsedAmount == null,
          );
        }
      } catch (_) {
        return PurchaseCheckResult(
          productTitle: sanitized.productTitle,
          merchantName: sanitized.merchantName,
          amountMinor: sanitized.totalMinor,
          currency: sanitized.currency,
          suggestedCategory: _guessCategory('${sanitized.productTitle} ${sanitized.visibleSummaryText}'),
          inferenceSource: InferenceSource.manual,
          needsManualTotal: sanitized.totalMinor == null,
          errorMessage: 'Couldn’t check with cloud AI.',
        );
      }
    }

    final parsedFromText = extractAmountFromReceiptText(
      sanitized.visibleSummaryText,
      fallbackCurrency: sanitized.currency,
    );
    final finalAmount = sanitized.totalMinor ?? parsedFromText?.amountMinor;

    return PurchaseCheckResult(
      productTitle: sanitized.productTitle,
      merchantName: sanitized.merchantName,
      amountMinor: finalAmount,
      currency: parsedFromText?.currency ?? sanitized.currency,
      suggestedCategory: _guessCategory('${sanitized.productTitle} ${sanitized.visibleSummaryText}'),
      inferenceSource: InferenceSource.manual,
      needsManualTotal: finalAmount == null,
      errorMessage: effectiveAllowCloud
          ? 'AI couldn’t read the checkout. Check the total.'
          : 'On-device AI is unavailable. Check the total.',
    );
  }

  @override
  Future<OnlineAlternativesResult> findCheaperOptions({
    required String productTitle,
    required String currency,
    required int currentAmountMinor,
  }) async {
    final safeTitle = productTitle.replaceAll(RegExp(r'[^\w\s\-.,()/]'), '').trim();
    final major = (currentAmountMinor / 100).toStringAsFixed(2);
    final query = 'Cheaper alternatives for $safeTitle under $currency $major';

    try {
      final nativeRes = await _channel.invokeMapMethod<String, dynamic>(
        'findCheaperOptionsGrounded',
        {
          'productTitle': safeTitle,
          'currency': currency,
          'currentAmountMinor': currentAmountMinor,
        },
      );
      if (nativeRes != null && (nativeRes['summaryText'] as String?)?.isNotEmpty == true) {
        final rawSources = (nativeRes['sources'] as List<dynamic>? ?? []);
        final sources = rawSources
            .map((s) => SearchSourceLink(
                  title: (s['title'] as String?) ?? 'Source',
                  uri: (s['uri'] as String?) ?? '',
                ))
            .where((s) => s.uri.isNotEmpty)
            .toList();
        return OnlineAlternativesResult(
          query: query,
          summaryText: nativeRes['summaryText'] as String,
          sources: sources,
          searchSuggestionsHtml: nativeRes['searchSuggestionsHtml'] as String?,
          modelName: (nativeRes['modelName'] as String?) ?? cloudModelName,
        );
      }
    } catch (_) {
      // Try Dart firebase_ai Google Search grounding fallback
    }

    if (enableFlutterCloudGrounding) {
      try {
        final ai = FirebaseAI.googleAI();
        final model = ai.generativeModel(
          model: cloudModelName,
          tools: [Tool.googleSearch()],
          generationConfig: GenerationConfig(
            temperature: 0.2,
            maxOutputTokens: 1024,
          ),
        );
        final response = await model.generateContent([
          Content.text(
            'Find 2-3 realistic cheaper alternatives for "$safeTitle" compared to $currency $major. Use one short line per option. Include the price when available. Skip the introduction and recap.',
          ),
        ]);
        final gm = response.candidates.isNotEmpty
            ? response.candidates.first.groundingMetadata
            : null;
        final sources = <SearchSourceLink>[];
        for (final chunk in gm?.groundingChunks ?? const []) {
          final web = chunk.web;
          if (web != null && web.uri != null && web.uri!.isNotEmpty) {
            sources.add(SearchSourceLink(
              title: web.title ?? web.uri!,
              uri: web.uri!,
            ));
          }
        }
        return OnlineAlternativesResult(
          query: query,
          summaryText: response.text ?? 'No lower prices found.',
          sources: sources,
          searchSuggestionsHtml: gm?.searchEntryPoint?.renderedContent,
          modelName: cloudModelName,
        );
      } catch (_) {
        return OnlineAlternativesResult(
          query: query,
          summaryText: '',
          sources: const [],
          errorMessage: 'Couldn’t search for prices. Try again.',
        );
      }
    }

    return OnlineAlternativesResult(
      query: query,
      summaryText: '',
      sources: const [],
      errorMessage: 'Online search is unavailable right now.',
    );
  }

  @override
  Future<({String? text, String? imagePath})?> consumePendingSharedContent() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'consumePendingSharedContent',
      );
      if (res == null) return null;
      final text = res['text'] as String?;
      final imagePath = res['imagePath'] as String?;
      if ((text == null || text.isEmpty) && (imagePath == null || imagePath.isEmpty)) {
        return null;
      }
      return (text: text, imagePath: imagePath);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _tryDecodeJson(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start == -1 || end == -1 || end <= start) return null;
    try {
      final decoded = jsonDecode(raw.substring(start, end + 1));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// Extracts the most likely transaction total and currency from multi-line OCR or alert text.
  static ({int amountMinor, String currency})? extractAmountFromReceiptText(
    String? rawText, {
    String fallbackCurrency = 'GHS',
  }) {
    if (rawText == null || rawText.trim().isEmpty) return null;

    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final priorityRe = RegExp(
      r'\b(total|order total|grand total|amount|paid|debit|sent|payment|spent|charge|subtotal|price)\b',
      caseSensitive: false,
    );
    final balanceRe = RegExp(
      r'\b(balance|available|remaining|bal)\b',
      caseSensitive: false,
    );

    ({int amountMinor, String currency})? parseLineAmount(
      String line, {
      required bool requireCurrencyOrDecimal,
    }) {
      // Strip timestamps, dates, percentages, and ref codes before scanning numbers.
      final cleaned = line
          .replaceAll(RegExp(r'\b\d{1,2}:\d{2}(?::\d{2})?\s*(?:[AP]M)?\b', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'\b\d{4}[-/]\d{1,2}[-/]\d{1,2}\b'), ' ')
          .replaceAll(RegExp(r'\b\d{1,2}[-/]\d{1,2}[-/]\d{2,4}\b'), ' ')
          .replaceAll(RegExp(r'\b\d+(?:\.\d+)?%'), ' ')
          .replaceAll(RegExp(r'\b(?:ref|txn|id|receipt)\s*[:#-]?\s*[A-Z0-9-]+\b', caseSensitive: false), ' ');

      final prefixMatch = RegExp(
        r'(GH[₵¢]|GHS|USD|\$|EUR|€|GBP|£|NGN|₦|KES|KSh)\s*(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?',
        caseSensitive: false,
      ).firstMatch(cleaned);
      if (prefixMatch != null) {
        final cur = _normalizeCurrencyToken(prefixMatch.group(1)!, fallbackCurrency);
        return _buildMoney(prefixMatch.group(2)!, prefixMatch.group(3), cur);
      }

      final suffixMatch = RegExp(
        r'(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?\s*(GHS|USD|EUR|GBP|NGN|KES)\b',
        caseSensitive: false,
      ).firstMatch(cleaned);
      if (suffixMatch != null) {
        final cur = _normalizeCurrencyToken(suffixMatch.group(3)!, fallbackCurrency);
        return _buildMoney(suffixMatch.group(1)!, suffixMatch.group(2), cur);
      }

      final decimalMatch = RegExp(
        r'(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})\b',
      ).firstMatch(cleaned);
      if (decimalMatch != null) {
        return _buildMoney(
          decimalMatch.group(1)!,
          decimalMatch.group(2),
          _detectCurrencyInText(cleaned, fallbackCurrency),
        );
      }

      if (!requireCurrencyOrDecimal) {
        final intMatch = RegExp(r'\b(\d{1,3}(?:,\d{3})+|\d+)\b').firstMatch(cleaned);
        if (intMatch != null) {
          return _buildMoney(
            intMatch.group(1)!,
            null,
            _detectCurrencyInText(cleaned, fallbackCurrency),
          );
        }
      }
      return null;
    }

    // 1. Prefer lines with explicit payment/total keywords (excluding balance lines).
    for (final line in lines.reversed) {
      if (priorityRe.hasMatch(line) && !balanceRe.hasMatch(line)) {
        final found = parseLineAmount(line, requireCurrencyOrDecimal: false);
        if (found != null && found.amountMinor > 0) return found;
      }
    }

    // 2. Next check lines with explicit currency symbols or decimals (excluding balance lines).
    for (final line in lines) {
      if (!balanceRe.hasMatch(line)) {
        final found = parseLineAmount(line, requireCurrencyOrDecimal: true);
        if (found != null && found.amountMinor > 0) return found;
      }
    }

    // 3. Do not treat bare status-bar numbers/clocks as transaction amounts.
    if (lines.length == 1 && looksLikeReceiptOrTransaction(lines.first)) {
      return parseLineAmount(lines.first, requireCurrencyOrDecimal: false);
    }
    return null;
  }

  static ({int amountMinor, String currency})? _buildMoney(
    String majorRaw,
    String? minorRaw,
    String currency,
  ) {
    final major = int.tryParse(majorRaw.replaceAll(',', ''));
    final minor = int.tryParse((minorRaw ?? '00').padRight(2, '0'));
    if (major == null || minor == null) return null;
    return (amountMinor: major * 100 + minor, currency: currency);
  }

  static String _normalizeCurrencyToken(String token, String fallbackCurrency) {
    final upper = token.toUpperCase();
    if (upper.startsWith('GH')) return 'GHS';
    if (upper == 'USD' || upper == r'$') return 'USD';
    if (upper == 'EUR' || upper == '€') return 'EUR';
    if (upper == 'GBP' || upper == '£') return 'GBP';
    if (upper == 'NGN' || upper == '₦') return 'NGN';
    if (upper == 'KES' || upper == 'KSH') return 'KES';
    return fallbackCurrency.toUpperCase();
  }

  static String _detectCurrencyInText(String text, String fallbackCurrency) {
    if (RegExp(r'GH[₵¢]|GHS|cedi', caseSensitive: false).hasMatch(text)) return 'GHS';
    if (RegExp(r'USD|\$', caseSensitive: false).hasMatch(text)) return 'USD';
    if (RegExp(r'EUR|€', caseSensitive: false).hasMatch(text)) return 'EUR';
    if (RegExp(r'GBP|£', caseSensitive: false).hasMatch(text)) return 'GBP';
    if (RegExp(r'NGN|₦', caseSensitive: false).hasMatch(text)) return 'NGN';
    if (RegExp(r'KES|KSh', caseSensitive: false).hasMatch(text)) return 'KES';
    return fallbackCurrency.toUpperCase();
  }

  /// Returns true when OCR text contains at least one currency, receipt, or payment indicator.
  static bool looksLikeReceiptOrTransaction(String text) {
    if (text.trim().isEmpty) return false;
    return RegExp(
      r'(GH[₵¢]|GHS|USD|\$|EUR|€|GBP|£|NGN|₦|KES|KSh|\b(receipt|invoice|order|total|subtotal|amount|paid|debit|credit|sent|transfer|momo|mobile money|payment|spent|transaction|merchant|store|checkout|price|tax|vat|ref)\b)',
      caseSensitive: false,
    ).hasMatch(text);
  }

  /// Condenses noisy OCR text from a screenshot into one clean essential summary line.
  static String? summarizeEssentialReceiptText({
    required String? rawOcrText,
    required String merchant,
    required int amountMinor,
    required String currency,
  }) {
    final text = rawOcrText?.trim() ?? '';
    if (text.isEmpty && amountMinor <= 0) return null;

    final lower = text.toLowerCase();
    final String prefix;
    final String verb;
    if (RegExp(r'\b(credit|received|deposit)\b').hasMatch(lower)) {
      prefix = 'Credit Alert';
      verb = 'received from';
    } else if (RegExp(r'\brefund\b').hasMatch(lower)) {
      prefix = 'Refund';
      verb = 'refunded from';
    } else if (RegExp(r'\b(debit|alert|momo|mobile money|transfer|sent|paid|payment|spent)\b')
        .hasMatch(lower)) {
      prefix = 'Debit Alert';
      verb = 'spent at';
    } else {
      prefix = 'Receipt';
      verb = 'at';
    }

    final dateMatch = RegExp(
      r'\b(\d{4}[-/]\d{1,2}[-/]\d{1,2}|\d{1,2}[-/]\d{1,2}[-/]\d{2,4}|(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+\d{1,2},?\s+\d{4})\b',
      caseSensitive: false,
    ).firstMatch(text);
    final datePart = dateMatch != null ? ' on ${dateMatch.group(1)}' : '';

    String? method;
    final viaMatch = RegExp(
      r'\bvia\s+([A-Za-z0-9 &.\-]{2,24}?)(?:\.|,|\n|\bRef\b|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (viaMatch != null) {
      method = viaMatch.group(1)!.trim();
    } else if (RegExp(r'\b(mtn\s+momo|telecel\s+cash|airteltigo\s+money|momo|mobile\s+money|apple\s+pay|bank\s+card|visa|mastercard)\b',
            caseSensitive: false)
        .firstMatch(text) case final m?) {
      method = m.group(1)!.trim();
    }
    final methodPart = (method != null && method.isNotEmpty) ? ' via $method' : '';

    final refMatch = RegExp(
      r'\b(?:Ref|Txn|Transaction\s*ID|Reference)\s*[:#-]?\s*([A-Z0-9-]{4,24})\b',
      caseSensitive: false,
    ).firstMatch(text);
    final refPart = refMatch != null ? ' Ref: ${refMatch.group(1)}.' : '';

    if (amountMinor > 0) {
      final majorStr = (amountMinor / 100).toStringAsFixed(2);
      final cleanMerchant = merchant.trim().isEmpty ? 'Merchant' : merchant.trim();
      return '$prefix: ${currency.toUpperCase()} $majorStr $verb $cleanMerchant$datePart$methodPart.$refPart';
    }

    // No amount detected: return at most 2 clean non-status-bar lines.
    final skipRe = RegExp(
      r'^(\d{1,2}:\d{2}(\s?[AP]M)?|5G|LTE|Wi-?Fi|\d{1,3}%|Done|Back|Close|Cancel)$',
      caseSensitive: false,
    );
    final cleanLines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.length >= 2 && !skipRe.hasMatch(l))
        .take(2)
        .toList();
    return cleanLines.isEmpty ? null : cleanLines.join(' — ');
  }

  static String _extractMerchantHint(String? rawText) {
    if (rawText == null || rawText.trim().isEmpty) return 'Manual entry';

    final labeledMatch = RegExp(
      r'(?:merchant|store|vendor|paid to|sent to|recipient)\s*[:\-]\s*([^\n]{2,40})',
      caseSensitive: false,
    ).firstMatch(rawText);
    if (labeledMatch != null) {
      return labeledMatch.group(1)!.trim();
    }

    final atMatch = RegExp(
      r'(?:at|to|from)\s+([A-Za-z][A-Za-z0-9 &.\-]{1,39}?)(?:\s+on\b|\s+via\b|[.\n]|$)',
      caseSensitive: false,
    ).firstMatch(rawText);
    if (atMatch != null) {
      return atMatch.group(1)!.trim();
    }

    final skipLineRe = RegExp(
      r'^(\d{1,2}:\d{2}(\s?[AP]M)?|5G|LTE|Wi-?Fi|\d{1,3}%|Done|Back|Close|Cancel|Receipt|Transaction|Payment|Details|Success|Successful|Completed|Order Summary)$',
      caseSensitive: false,
    );
    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.length < 2 || skipLineRe.hasMatch(line)) continue;
      if (RegExp(r'^[\d.,\s:/-]+$').hasMatch(line)) continue;
      return line.length > 40 ? line.substring(0, 40) : line;
    }

    return 'Receipt entry';
  }

  static String _guessCategory(String text) {
    final lower = text.toLowerCase();
    if (RegExp(r'mart|market|grocer|supermarket|produce|food').hasMatch(lower)) {
      return 'Groceries';
    }
    if (RegExp(r'bolt|uber|ride|fuel|transport|taxi|bus').hasMatch(lower)) {
      return 'Transport';
    }
    if (RegExp(r'ecg|water|bill|electric|internet|rent|utility|prepaid').hasMatch(lower)) {
      return 'Bills & Utilities';
    }
    if (RegExp(r'earbud|sneaker|shoe|lamp|shirt|shop|electronics|store').hasMatch(lower)) {
      return 'Shopping';
    }
    if (RegExp(r'cafe|restaurant|lunch|dinner|coffee').hasMatch(lower)) {
      return 'Dining';
    }
    return 'Other';
  }
}
