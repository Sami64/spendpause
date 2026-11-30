import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';

import '../domain/models.dart';
import '../domain/receipt_text_validation.dart';
import '../domain/sanitizer.dart';
import 'ai_model_config.dart';
import 'grounded_price_search.dart';
import 'receipt_cloud_inference.dart';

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

  /// Receipt photos may use cloud Gemini only when explicitly permitted.
  Future<ReceiptDraft> interpretPrivateReceipt({
    required String sourceChannel,
    String? rawText,
    String? imagePath,
    String fallbackCurrency = 'GHS',
    bool allowPhotoCloudFallback = false,
    bool retryPhotoInCloud = false,
  });

  /// Checks sanitized text using the configured fallback preference. A photo
  /// goes to the cloud only on an explicitly confirmed [retryPhotoInCloud].
  Future<PurchaseCheckResult> checkPurchase({
    required String merchantName,
    required String productTitle,
    required String visibleSummaryText,
    required bool allowCloudFallback,
    String currency = 'GHS',
    int? totalMinor,
    String? imagePath,
    bool retryPhotoInCloud = false,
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
    this.appCheckConfigured,
    this.receiptCloudInference = interpretReceiptPhotoInCloud,
  }) : _channel = channel ?? const MethodChannel('com.spendpause.app/ai_logic');

  final MethodChannel _channel;
  final bool enableFlutterCloudGrounding;
  final bool? appCheckConfigured;
  final Future<Map<String, dynamic>?> Function(String, String, String)
      receiptCloudInference;

  static const String cloudModelName = AiModelConfig.defaultModel;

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
          appCheckReady:
              appCheckConfigured ?? (res['appCheckReady'] as bool?) ?? false,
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
    bool allowPhotoCloudFallback = false,
    bool retryPhotoInCloud = false,
  }) async {
    final hasImage = imagePath != null && imagePath.isNotEmpty;
    final text = rawText?.trim() ?? '';
    final sourceHash = computeSourceHash('$text|${imagePath ?? ''}|$sourceChannel');
    final skipOnDevice = hasImage && allowPhotoCloudFallback && retryPhotoInCloud;
    Map<String, dynamic>? fields;
    String? localPhotoFailure;
    String? appleVisionText;
    if (!skipOnDevice) {
      try {
        final response = await _channel.invokeMapMethod<String, dynamic>(
          'interpretPrivateReceiptLocalOnly',
          {
            'rawText': hasImage ? null : rawText,
            'imagePath': imagePath,
            'fallbackCurrency': fallbackCurrency,
          },
        );
        localPhotoFailure = response?['localPhotoFailure'] as String?;
        if (response?['inferenceSource'] == 'ON_DEVICE') {
          fields = response;
        }
        if (response?['ocrEngine'] == 'apple-vision') {
          final extracted = (response?['extractedText'] as String?)?.trim();
          if (extracted != null && extracted.isNotEmpty) {
            appleVisionText = extracted;
          }
        }
      } on MissingPluginException {
        localPhotoFailure = 'unavailable';
      } on PlatformException catch (error) {
        debugPrint('Local receipt inference failed (${error.code}).');
      }
    }

    var source = fields == null ? InferenceSource.manual : InferenceSource.onDevice;
    var modelName = fields?['modelName'] as String?;
    if (hasImage && appleVisionText != null && fields?['isReceipt'] != false) {
      final wordAmount = _extractWordAmountFromText(
        appleVisionText,
        fallbackCurrency: fallbackCurrency,
      );
      final ocrAmount = extractAmountFromReceiptText(
        appleVisionText,
        fallbackCurrency: fallbackCurrency,
      );
      final verifiedAmount = _resolveVerifiedVisionAmount(
        existingAmountMinor: (fields?['amountMinor'] as num?)?.toInt() ?? 0,
        wordAmount: wordAmount,
        ocrAmount: ocrAmount,
      );
      if (verifiedAmount != null && verifiedAmount.amountMinor > 0) {
        if (fields == null) {
          fields = {
            'isReceipt': true,
            'merchant': _extractMerchantHint(appleVisionText),
            'amountMinor': verifiedAmount.amountMinor,
            'currency': verifiedAmount.currency,
            'suggestedCategory': _guessCategory(appleVisionText),
            'confidence': 0.78,
          };
          source = InferenceSource.onDevice;
          modelName = 'apple-vision-ocr';
        } else {
          fields = {
            ...fields,
            'amountMinor': verifiedAmount.amountMinor,
            if ((fields['currency'] as String?)?.trim().isEmpty ?? true)
              'currency': verifiedAmount.currency,
          };
        }
      }
    }

    var cloudFailed = false;
    if (hasImage && allowPhotoCloudFallback &&
        fields?['isReceipt'] != false &&
        ((fields?['amountMinor'] as num?)?.toInt() ?? 0) <= 0) {
      try {
        final receiptModel = AiModelConfig.model(AiModelConfig.receiptKey);
        final cloud = await receiptCloudInference(
          imagePath, fallbackCurrency, receiptModel,
        );
        if (cloud != null) {
          fields = cloud;
          source = defaultTargetPlatform == TargetPlatform.iOS
              ? InferenceSource.cloudAi
              : InferenceSource.inCloud;
          modelName = receiptModel;
        } else {
          cloudFailed = true;
        }
      } on Exception catch (error) {
        debugPrint('Cloud receipt inference failed (${error.runtimeType}).');
        cloudFailed = true;
      }
    }

    final rejected = fields?['isReceipt'] == false;
    // Keep the existing amount-only fallback for text that the user supplies.
    final textAmount = !hasImage && !rejected &&
            (sourceChannel != 'share' || looksLikeReceiptOrTransaction(text))
        ? extractAmountFromReceiptText(text, fallbackCurrency: fallbackCurrency)
        : null;
    final modelAmount = (fields?['amountMinor'] as num?)?.toInt() ?? 0;
    final amount = rejected ? 0 : (modelAmount > 0 ? modelAmount : textAmount?.amountMinor ?? 0);
    final modelCurrency = (fields?['currency'] as String?)?.trim().toUpperCase();
    final currency = modelAmount > 0 && RegExp(r'^[A-Z]{3}$').hasMatch(modelCurrency ?? '')
        ? modelCurrency!
        : (textAmount?.currency ?? fallbackCurrency);
    final name = (fields?['merchant'] as String?)?.trim() ?? '';
    final merchant = rejected ||
            const {'receipt', 'receipt entry', 'manual entry', 'null'}.contains(name.toLowerCase()) ||
            ReceiptTextValidation.looksLikeAddress(name)
        ? ''
        : name;
    final category = rejected ? '' : (fields?['suggestedCategory'] as String?)?.trim() ?? '';
    final String? errorMessage;
    if (rejected || (sourceChannel == 'share' && !hasImage && amount == 0 &&
        !looksLikeReceiptOrTransaction(text))) {
      errorMessage = 'This does not look like a receipt or payment alert.';
    } else if (hasImage && amount == 0) {
      errorMessage = switch ((source, cloudFailed, localPhotoFailure)) {
        (_, true, _) =>
          'Cloud AI couldn’t process this photo. You can enter the details manually.',
        (InferenceSource.inCloud || InferenceSource.cloudAi, _, _) =>
          'Cloud AI couldn’t identify the total. Enter the amount manually.',
        (_, _, 'unavailable') =>
          'On-device AI isn’t available on this phone.',
        (_, _, 'notReady') =>
          'The on-device AI model needs to finish downloading first.',
        _ =>
          'On-device AI couldn’t read the total from this photo.',
      };
    } else if (!hasImage && text.isEmpty) {
      errorMessage = 'Paste receipt text or import a photo first.';
    } else {
      errorMessage = null;
    }

    return ReceiptDraft(
      id: 'draft_${DateTime.now().microsecondsSinceEpoch}',
      merchant: merchant,
      itemSummary: merchant.isEmpty && amount > 0
          ? 'Total found. Add the transaction name before saving.'
          : (fields?['itemSummary'] as String?) ?? '',
      amountMinor: amount,
      currency: currency,
      suggestedCategory: category.isEmpty || category == 'null' ? 'Other' : category,
      occurredAt: DateTime.now(),
      inferenceSource: source,
      modelName: modelName,
      sourceHash: sourceHash,
      sourceChannel: sourceChannel,
      rawSnippet: amount > 0 ? '$currency ${(amount / 100).toStringAsFixed(2)}' : null,
      confidence: (fields?['confidence'] as num?)?.toDouble() ?? 0,
      errorMessage: errorMessage,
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
    if (imagePath != null && imagePath.isNotEmpty) {
      final draft = await interpretPrivateReceipt(
        sourceChannel: 'checkout',
        imagePath: imagePath,
        fallbackCurrency: currency,
        allowPhotoCloudFallback: retryPhotoInCloud,
        retryPhotoInCloud: retryPhotoInCloud,
      );
      final amount = draft.amountMinor > 0 ? draft.amountMinor : totalMinor;
      return PurchaseCheckResult(
        productTitle: draft.merchant,
        merchantName: merchantName,
        amountMinor: amount,
        currency: draft.currency,
        suggestedCategory: draft.suggestedCategory,
        inferenceSource: draft.inferenceSource,
        modelName: draft.modelName,
        confidence: draft.confidence,
        needsManualTotal: amount == null,
        errorMessage: draft.errorMessage,
      );
    }

    final sanitized = PurchaseSanitizer.sanitize(
      merchantName: merchantName,
      productTitle: productTitle,
      visibleSummaryText: visibleSummaryText,
      currency: currency,
      totalMinor: totalMinor,
    );

    final effectiveAllowCloud = allowCloudFallback;
    final checkoutModel = AiModelConfig.model(AiModelConfig.checkoutKey);

    try {
      final nativeRes = await _channel.invokeMapMethod<String, dynamic>(
        'checkPurchaseHybrid',
        {
          ...sanitized.toAllowlistedMap(),
          'allowCloudFallback': effectiveAllowCloud,
          'cloudModelName': checkoutModel,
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
        return PurchaseCheckResult(
          productTitle: productTitle,
          merchantName: (nativeRes['merchantName'] as String?) ?? sanitized.merchantName,
          amountMinor: amount,
          currency: resCurrency,
          suggestedCategory: category,
          inferenceSource: source,
          modelName: nativeRes['modelName'] as String?,
          fallbackReason: nativeRes['fallbackReason'] as String?,
          confidence: (nativeRes['confidence'] as num?)?.toDouble() ?? 0.85,
          needsManualTotal: amount == null,
          extractedText: extractedText,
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
          model: checkoutModel,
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
            modelName: checkoutModel,
            fallbackReason: 'The on-device check could not be completed.',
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
  }) => searchGroundedLowerPrices(
    productTitle: productTitle,
    currency: currency,
    currentAmountMinor: currentAmountMinor,
    enabled: enableFlutterCloudGrounding,
    modelName: AiModelConfig.model(AiModelConfig.searchKey),
  );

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

  static ({int amountMinor, String currency})? _resolveVerifiedVisionAmount({
    required int existingAmountMinor,
    ({int amountMinor, String currency})? wordAmount,
    ({int amountMinor, String currency})? ocrAmount,
  }) {
    if (wordAmount != null && wordAmount.amountMinor > 0) {
      final isPowerOfTenMismatch = existingAmountMinor > 0 &&
          (wordAmount.amountMinor == existingAmountMinor * 10 ||
              wordAmount.amountMinor == existingAmountMinor * 100);
      if (existingAmountMinor <= 0 ||
          isPowerOfTenMismatch ||
          ocrAmount?.amountMinor == wordAmount.amountMinor) {
        return wordAmount;
      }
    }
    if (ocrAmount != null && ocrAmount.amountMinor > 0) {
      final isPowerOfTenMismatch = existingAmountMinor > 0 &&
          (ocrAmount.amountMinor == existingAmountMinor * 10 ||
              ocrAmount.amountMinor == existingAmountMinor * 100);
      if (existingAmountMinor <= 0 || isPowerOfTenMismatch) {
        return ocrAmount;
      }
    }
    return null;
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
      r'\b(grand total|order total|amount paid|total|amount|paid|debit|sent|payment|spent|charge|price)\b',
      caseSensitive: false,
    );
    final subtotalRe = RegExp(r'\bsubtotal\b', caseSensitive: false);
    final balanceRe = RegExp(
      r'\b(balance|available|remaining|bal)\b',
      caseSensitive: false,
    );

    ({int amountMinor, String currency})? parseLineAmount(
      String line, {
      required bool requireCurrencyOrDecimal,
    }) {
      // Strip timestamps, dates, phone numbers, percentages, and ref codes before scanning numbers.
      final cleaned = line
          .replaceAll(RegExp(r'\b\d{1,2}:\d{2}(?::\d{2})?\s*(?:[AP]M)?\b', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'\b\d{4}[-/]\d{1,2}[-/]\d{1,2}\b'), ' ')
          .replaceAll(RegExp(r'\b\d{1,2}[-/]\d{1,2}[-/]\d{2,4}\b'), ' ')
          .replaceAll(RegExp(r'\+\d[\d\s\-]{7,}'), ' ')
          .replaceAll(RegExp(r'\b0\d{2,3}[\s\-]?\d{3}[\s\-]?\d{4}\b'), ' ')
          .replaceAll(RegExp(r'\b\d+(?:\.\d+)?%'), ' ')
          .replaceAll(RegExp(r'\b(?:ref|txn|id|receipt)\s*[:#-]?\s*[A-Z0-9-]+\b', caseSensitive: false), ' ');

      final prefixMatch = RegExp(
        r'(GH[₵¢]|GHC|GHS|USD|\$|EUR|€|GBP|£|NGN|₦|KES|KSh|[₵¢])\s*[:\-]?\s*(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?',
        caseSensitive: false,
      ).firstMatch(cleaned);
      if (prefixMatch != null) {
        final cur = _normalizeCurrencyToken(prefixMatch.group(1)!, fallbackCurrency);
        return _buildMoney(prefixMatch.group(2)!, prefixMatch.group(3), cur);
      }

      final suffixMatch = RegExp(
        r'(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?\s*(GHS|GHC|USD|EUR|GBP|NGN|KES)\b',
        caseSensitive: false,
      ).firstMatch(cleaned);
      if (suffixMatch != null) {
        final cur = _normalizeCurrencyToken(suffixMatch.group(3)!, fallbackCurrency);
        return _buildMoney(suffixMatch.group(1)!, suffixMatch.group(2), cur);
      }

      final decimalMatch = RegExp(
        r'(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})\b',
      ).allMatches(cleaned).lastOrNull;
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

    // 1. Prefer lines with explicit payment/total keywords (and adjacent value line if split).
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = lines[i];
      if ((priorityRe.hasMatch(line) || subtotalRe.hasMatch(line)) && !balanceRe.hasMatch(line)) {
        final sameLine = parseLineAmount(line, requireCurrencyOrDecimal: false);
        if (sameLine != null && sameLine.amountMinor > 0) return sameLine;
        if (i + 1 < lines.length && !balanceRe.hasMatch(lines[i + 1])) {
          final nextLine = parseLineAmount(lines[i + 1], requireCurrencyOrDecimal: true);
          if (nextLine != null && nextLine.amountMinor > 0) return nextLine;
        }
      }
    }

    // 2. Check written-out English amounts (e.g. "ONE HUNDRED AND FIFTY THREE GHANA CEDIS").
    final wordAmount = _extractWordAmountFromText(rawText, fallbackCurrency: fallbackCurrency);
    if (wordAmount != null && wordAmount.amountMinor > 0) return wordAmount;

    // 3. Check lines with explicit currency symbols or decimals from bottom up (excluding balance lines).
    for (final line in lines.reversed) {
      if (!balanceRe.hasMatch(line)) {
        final found = parseLineAmount(line, requireCurrencyOrDecimal: true);
        if (found != null && found.amountMinor > 0) return found;
      }
    }

    // 4. Do not treat bare status-bar numbers/clocks as transaction amounts.
    if (lines.length == 1 && looksLikeReceiptOrTransaction(lines.first)) {
      return parseLineAmount(lines.first, requireCurrencyOrDecimal: false);
    }
    return null;
  }

  static ({int amountMinor, String currency})? _extractWordAmountFromText(
    String rawText, {
    required String fallbackCurrency,
  }) {
    final normalized = rawText
        .toLowerCase()
        .replaceAll(RegExp(r'[-/]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    const wordValues = <String, int>{
      'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4,
      'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9,
      'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13, 'fourteen': 14,
      'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18, 'nineteen': 19,
      'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50,
      'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90,
    };

    int? parseWords(String phrase) {
      var total = 0;
      var current = 0;
      var matchedAny = false;
      for (final token in phrase.trim().split(RegExp(r'\s+'))) {
        if (token.isEmpty || token == 'and' || token == 'only') continue;
        final unit = wordValues[token];
        if (unit != null) {
          current += unit;
          matchedAny = true;
        } else if (token == 'hundred') {
          current = (current == 0 ? 1 : current) * 100;
          matchedAny = true;
        } else if (token == 'thousand') {
          total += (current == 0 ? 1 : current) * 1000;
          current = 0;
          matchedAny = true;
        } else if (token == 'million') {
          total += (current == 0 ? 1 : current) * 1000000;
          current = 0;
          matchedAny = true;
        } else {
          return null;
        }
      }
      return matchedAny ? total + current : null;
    }

    const numWord =
        r'(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|and)';
    final pattern = RegExp(
      '\\b($numWord(?:\\s+$numWord)*)\\s+'
      r'(ghana\s+cedis?|cedis?|ghs|dollars?|usd|pounds?|euros?|naira|shillings?)'
      '(?:\\s+(?:and\\s+)?($numWord(?:\\s+$numWord)*)\\s+(?:pesewas?|cents?|pence|kobo))?\\b',
    );
    final match = pattern.firstMatch(normalized);
    if (match == null) return null;

    final major = parseWords(match.group(1)!);
    if (major == null || major <= 0) return null;
    final subGroup = match.group(3);
    final minor = subGroup == null ? 0 : (parseWords(subGroup) ?? 0);
    if (minor < 0 || minor >= 100) return null;

    final currencyPhrase = match.group(2)!;
    final currency = _detectCurrencyInText(currencyPhrase, fallbackCurrency);
    return (amountMinor: major * 100 + minor, currency: currency);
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
    if (upper.startsWith('GH') || upper == '₵' || upper == '¢') return 'GHS';
    if (upper == 'USD' || upper == r'$') return 'USD';
    if (upper == 'EUR' || upper == '€') return 'EUR';
    if (upper == 'GBP' || upper == '£') return 'GBP';
    if (upper == 'NGN' || upper == '₦') return 'NGN';
    if (upper == 'KES' || upper == 'KSH') return 'KES';
    return fallbackCurrency.toUpperCase();
  }

  static String _detectCurrencyInText(String text, String fallbackCurrency) {
    if (RegExp(r'GH[₵¢]|GHC|GHS|cedi|[₵¢]', caseSensitive: false).hasMatch(text)) return 'GHS';
    if (RegExp(r'USD|dollar|\$', caseSensitive: false).hasMatch(text)) return 'USD';
    if (RegExp(r'EUR|euro|€', caseSensitive: false).hasMatch(text)) return 'EUR';
    if (RegExp(r'GBP|pound|£', caseSensitive: false).hasMatch(text)) return 'GBP';
    if (RegExp(r'NGN|naira|₦', caseSensitive: false).hasMatch(text)) return 'NGN';
    if (RegExp(r'KES|KSh|shilling', caseSensitive: false).hasMatch(text)) return 'KES';
    return fallbackCurrency.toUpperCase();
  }

  /// Returns true when OCR text contains at least one currency, receipt, or payment indicator.
  static bool looksLikeReceiptOrTransaction(String text) {
    if (text.trim().isEmpty) return false;
    return RegExp(
      r'(GH[₵¢]|GHC|GHS|USD|\$|EUR|€|GBP|£|NGN|₦|KES|KSh|[₵¢]|\b(receipt|invoice|order|total|subtotal|amount|paid|debit|credit|sent|transfer|momo|mobile money|payment|spent|transaction|merchant|store|checkout|price|tax|vat|ref|cedis?)\b)',
      caseSensitive: false,
    ).hasMatch(text);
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
