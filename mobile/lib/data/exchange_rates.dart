import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ExchangeRates {
  final _pending = <(String, String), Future<double?>>{};
  final _cache = <(String, String), ({double rate, DateTime fetchedAt})>{};

  Future<double?> rate(String from, String to) async {
    final key = (from.toUpperCase(), to.toUpperCase());
    final code = RegExp(r'^[A-Z]{3}$');
    if (!code.hasMatch(key.$1) || !code.hasMatch(key.$2)) return null;
    if (key.$1 == key.$2) return 1;
    final now = DateTime.now();
    final cached = _cache[key];
    if (cached != null &&
        now.difference(cached.fetchedAt) < const Duration(hours: 12)) {
      return cached.rate;
    }

    return _pending.putIfAbsent(key, () async {
      try {
        final rate = await _fetch(key);
        if (rate != null) _cache[key] = (rate: rate, fetchedAt: DateTime.now());
        return rate;
      } finally {
        _pending.remove(key);
      }
    });
  }

  Future<double?> _fetch((String, String) key) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final result = await (() async {
        final request = await client.getUrl(
          Uri.https('api.frankfurter.dev', '/v2/rate/${key.$1}/${key.$2}'),
        );
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) return null;
        final data = jsonDecode(await response.transform(utf8.decoder).join());
        if (data is! Map || data['base'] != key.$1 || data['quote'] != key.$2) {
          return null;
        }
        final rate = data['rate'];
        return rate is num && rate.isFinite && rate > 0
            ? rate.toDouble()
            : null;
      })().timeout(const Duration(seconds: 6));
      return result;
    } on IOException {
      return null;
    } on TimeoutException {
      return null;
    } on FormatException {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
