class Money {
  static const Map<String, String> _symbols = {
    'GHS': 'GH₵',
    'USD': r'$',
    'EUR': '€',
    'GBP': '£',
    'NGN': '₦',
    'KES': 'KSh ',
  };

  static String format(int amountMinor, {String currency = 'GHS'}) {
    final code = currency.toUpperCase();
    final symbol = _symbols[code] ?? '$code ';
    final negative = amountMinor < 0;
    final absVal = amountMinor.abs();
    final major = absVal ~/ 100;
    final minor = absVal % 100;

    final majorStr = _addThousandsSeparators(major);
    final decimalPart = minor == 0 ? '' : '.${minor.toString().padLeft(2, '0')}';
    return '${negative ? '-' : ''}$symbol$majorStr$decimalPart';
  }

  static String _addThousandsSeparators(int value) {
    final digits = value.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      final fromRight = digits.length - i;
      if (i > 0 && fromRight % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }

  /// Parses major-unit user input like "550", "80.50", "GH₵100.00" into minor units.
  /// Returns null if input is empty, invalid, or represents an ambiguous range.
  static ({int amountMinor, String currency})? parse(
    String raw, {
    String fallbackCurrency = 'GHS',
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // Reject ranges like "GH₵120 - GH₵145"
    if (RegExp(r'\d[\d,.]*\s*[-–—]+\s*(?:GH[₵¢]|GHS|\$|€|£)?\s*\d', caseSensitive: false)
        .hasMatch(trimmed)) {
      return null;
    }

    var currency = fallbackCurrency.toUpperCase();
    if (RegExp(r'GH[₵¢]|GHS|cedi', caseSensitive: false).hasMatch(trimmed)) {
      currency = 'GHS';
    } else if (RegExp(r'USD|\$', caseSensitive: false).hasMatch(trimmed)) {
      currency = 'USD';
    } else if (RegExp(r'EUR|€', caseSensitive: false).hasMatch(trimmed)) {
      currency = 'EUR';
    } else if (RegExp(r'GBP|£', caseSensitive: false).hasMatch(trimmed)) {
      currency = 'GBP';
    }

    final currencyCode = RegExp(r'^(?:([A-Za-z]{3})\s+(?=\d))|(?:\d\s+([A-Za-z]{3})$)').firstMatch(trimmed);
    final explicitCode = currencyCode?.group(1) ?? currencyCode?.group(2);
    if (explicitCode != null) currency = explicitCode.toUpperCase();

    final match = RegExp(r'(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?').firstMatch(trimmed);
    if (match == null) return null;

    final major = int.tryParse(match.group(1)!.replaceAll(',', ''));
    final minorStr = (match.group(2) ?? '00').padRight(2, '0');
    final minor = int.tryParse(minorStr);
    if (major == null || minor == null) return null;

    return (amountMinor: major * 100 + minor, currency: currency);
  }
}
