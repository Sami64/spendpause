class SanitizedPurchasePayload {
  const SanitizedPurchasePayload({
    required this.merchantName,
    required this.productTitle,
    required this.currency,
    required this.visibleSummaryText,
    this.totalMinor,
  });

  final String merchantName;
  final String productTitle;
  final String currency;
  final int? totalMinor;
  final String visibleSummaryText;

  Map<String, Object?> toAllowlistedMap() => {
        'merchantName': merchantName,
        'productTitle': productTitle,
        'currency': currency,
        'totalMinor': totalMinor,
        'visibleSummaryText': visibleSummaryText,
      };
}

class PurchaseSanitizer {
  static final _emailRe =
      RegExp(r'\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b', caseSensitive: false);
  static final _phoneRe = RegExp(r'(?:\+?\d[\d\s\-()]{7,}\d)');
  static final _cardRe = RegExp(r'\b(?:\d[ -]*?){13,19}\b');
  static final _sensitiveLineRe = RegExp(
    r'(?:account\s*(?:no|number|balance)|tracked\s*balance|card\s*number|cvv|cvc|expiry|billing\s*address|shipping\s*address|momo\s*number|iban|routing)',
    caseSensitive: false,
  );

  static String _clean(String raw, int maxLen) {
    final lines = raw
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !_sensitiveLineRe.hasMatch(l));

    final redacted = lines
        .join('\n')
        .replaceAll(_emailRe, '[redacted]')
        .replaceAll(_cardRe, '[redacted]')
        .replaceAll(_phoneRe, '[redacted]')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();

    return redacted.length > maxLen ? redacted.substring(0, maxLen) : redacted;
  }

  static SanitizedPurchasePayload sanitize({
    required String merchantName,
    required String productTitle,
    required String visibleSummaryText,
    String currency = 'GHS',
    int? totalMinor,
  }) {
    final normalizedCurrency =
        RegExp(r'^[A-Z]{3}$').hasMatch(currency.trim().toUpperCase())
            ? currency.trim().toUpperCase()
            : 'GHS';

    final cleanMerchant = _clean(merchantName, 80);
    final cleanProduct = _clean(productTitle, 160);
    final cleanSummary = _clean(visibleSummaryText, 400);

    return SanitizedPurchasePayload(
      merchantName: cleanMerchant.isEmpty ? 'Store' : cleanMerchant,
      productTitle: cleanProduct.isEmpty ? 'Purchase check' : cleanProduct,
      currency: normalizedCurrency,
      totalMinor: (totalMinor != null && totalMinor >= 0) ? totalMinor : null,
      visibleSummaryText: cleanSummary,
    );
  }
}
