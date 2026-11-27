import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/services.dart';

import '../domain/models.dart';
import '../domain/money.dart';
import '../domain/sanitizer.dart';

class NativeAiDiagnostics {
  const NativeAiDiagnostics({
    required this.platform,
    required this.localModelAvailable,
    required this.localModelDescription,
    required this.appCheckReady,
  });

  final String platform;
  final bool localModelAvailable;
  final String localModelDescription;
  final bool appCheckReady;
}

abstract class SpendPauseAiGateway {
  Future<NativeAiDiagnostics> getDiagnostics();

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
      final res = await _channel.invokeMapMethod<String, dynamic>('getDiagnostics');
      if (res != null) {
        return NativeAiDiagnostics(
          platform: (res['platform'] as String?) ?? 'native',
          localModelAvailable: (res['localModelAvailable'] as bool?) ?? false,
          localModelDescription:
              (res['localModelDescription'] as String?) ?? 'Unavailable',
          appCheckReady: (res['appCheckReady'] as bool?) ?? false,
        );
      }
    } catch (_) {
      // Fallback for test / unsupported desktop host
    }
    return const NativeAiDiagnostics(
      platform: 'flutter-host',
      localModelAvailable: false,
      localModelDescription: 'Native on-device adapter not active on this host',
      appCheckReady: false,
    );
  }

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
        final amount = (nativeRes['amountMinor'] as num?)?.toInt();
        final merchant = (nativeRes['merchant'] as String?)?.trim();
        final category = (nativeRes['suggestedCategory'] as String?)?.trim();
        final currency = (nativeRes['currency'] as String?)?.trim().toUpperCase();

        final extractedText = (nativeRes['extractedText'] as String?)?.trim();
        final statusNote = (nativeRes['statusNote'] as String?)?.trim();
        return ReceiptDraft(
          id: 'draft_${DateTime.now().microsecondsSinceEpoch}',
          merchant: (merchant != null && merchant.isNotEmpty)
              ? merchant
              : 'Receipt entry',
          itemSummary: statusNote ?? (nativeRes['itemSummary'] as String?) ?? '',
          amountMinor: (amount != null && amount >= 0) ? amount : 0,
          currency: (currency != null && currency.length == 3)
              ? currency
              : fallbackCurrency,
          suggestedCategory:
              (category != null && category.isNotEmpty) ? category : 'Other',
          occurredAt: DateTime.now(),
          inferenceSource:
              verifiedLocal ? InferenceSource.onDevice : InferenceSource.manual,
          modelName: verifiedLocal ? (nativeRes['modelName'] as String?) : null,
          sourceHash: sourceHash,
          sourceChannel: sourceChannel,
          rawSnippet: (extractedText != null && extractedText.isNotEmpty)
              ? extractedText
              : rawText,
          confidence: (nativeRes['confidence'] as num?)?.toDouble() ?? 0.8,
        );
      }
    } catch (_) {
      // Fall through to honest manual draft extraction without claiming on-device AI
    }

    // Deterministic pre-fill for manual review (labelled "Entered manually", NEVER "Processed on this device")
    final parsed = rawText != null
        ? Money.parse(rawText, fallbackCurrency: fallbackCurrency)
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
        final amount = (nativeRes['amountMinor'] as num?)?.toInt() ?? sanitized.totalMinor;
        final resCurrency =
            (nativeRes['currency'] as String?)?.toUpperCase() ?? sanitized.currency;
        return PurchaseCheckResult(
          productTitle: (nativeRes['productTitle'] as String?) ?? sanitized.productTitle,
          merchantName: (nativeRes['merchantName'] as String?) ?? sanitized.merchantName,
          amountMinor: amount,
          currency: resCurrency,
          suggestedCategory: (nativeRes['suggestedCategory'] as String?) ?? 'Shopping',
          inferenceSource: source,
          modelName: nativeRes['modelName'] as String?,
          confidence: (nativeRes['confidence'] as num?)?.toDouble() ?? 0.85,
          needsManualTotal: amount == null,
          extractedText: (nativeRes['extractedText'] as String?)?.trim(),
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
      } catch (e) {
        return PurchaseCheckResult(
          productTitle: sanitized.productTitle,
          merchantName: sanitized.merchantName,
          amountMinor: sanitized.totalMinor,
          currency: sanitized.currency,
          suggestedCategory: _guessCategory('${sanitized.productTitle} ${sanitized.visibleSummaryText}'),
          inferenceSource: InferenceSource.manual,
          needsManualTotal: sanitized.totalMinor == null,
          errorMessage: 'Cloud fallback unavailable: $e',
        );
      }
    }

    final parsedFromText = Money.parse(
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
          ? 'Local model unavailable; switched to manual entry.'
          : 'Local model unavailable and cloud fallback is disabled.',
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
            'Find 2-3 realistic cheaper alternatives for "$safeTitle" compared to $currency $major. Keep concise.',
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
          summaryText: response.text ?? 'No alternatives returned.',
          sources: sources,
          searchSuggestionsHtml: gm?.searchEntryPoint?.renderedContent,
          modelName: cloudModelName,
        );
      } catch (e) {
        return OnlineAlternativesResult(
          query: query,
          summaryText: '',
          sources: const [],
          errorMessage: 'Online search is unavailable right now. Tap Retry to try again. ($e)',
        );
      }
    }

    return OnlineAlternativesResult(
      query: query,
      summaryText: '',
      sources: const [],
      errorMessage: 'Online search is unavailable offline. Tap Retry when connected.',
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

  static String _extractMerchantHint(String? rawText) {
    if (rawText == null || rawText.trim().isEmpty) return 'Manual entry';
    final atMatch = RegExp(
      r'(?:at|to|from)\s+([A-Za-z0-9 &.\-]{2,40}?)(?:\s+on\b|\s+via\b|[.\n]|$)',
      caseSensitive: false,
    ).firstMatch(rawText);
    if (atMatch != null) {
      return atMatch.group(1)!.trim();
    }
    return rawText.trim().split('\n').first.trim().substring(
          0,
          rawText.trim().split('\n').first.trim().length.clamp(1, 40),
        );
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
