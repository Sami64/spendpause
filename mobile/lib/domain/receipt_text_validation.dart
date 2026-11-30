abstract final class ReceiptTextValidation {
  static bool looksLikeAddress(String name) {
    final street = RegExp(
      r'\b(?:street|road|avenue|lane|drive|boulevard|highway|close)\b',
      caseSensitive: false,
    );
    final addressNumber = RegExp(r'\b\d+[a-z]?\b', caseSensitive: false);
    final postalCode = RegExp(
      r'(?:,\s*(?:[A-Z]\d{2}|\d{5}(?:-\d{4})?)|^\p{L}+\s+0\d{4})$',
      unicode: true,
    );
    return postalCode.hasMatch(name) ||
        (street.hasMatch(name) && addressNumber.hasMatch(name));
  }
}

bool canSearchLowerPrice(String title, int? amountMinor) {
  final name = title.trim();
  return amountMinor != null &&
      amountMinor > 0 &&
      name.length <= 160 &&
      RegExp(r'\p{L}', unicode: true).hasMatch(name) &&
      !const {
        'purchase check',
        'receipt entry',
        'store',
      }.contains(name.toLowerCase()) &&
      !ReceiptTextValidation.looksLikeAddress(name);
}
