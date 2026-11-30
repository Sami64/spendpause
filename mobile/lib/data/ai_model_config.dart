import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart' show debugPrint;

class AiModelConfig {
  static const defaultModel = 'gemini-3.5-flash-lite';
  static const checkoutKey = 'ai_checkout_model';
  static const receiptKey = 'ai_receipt_model';
  static const searchKey = 'ai_search_model';
  static const coachKey = 'ai_coach_model';
  static const defaults = {
    checkoutKey: defaultModel,
    receiptKey: defaultModel,
    searchKey: defaultModel,
    coachKey: defaultModel,
  };
  static final _modelId = RegExp(r'^gemini-[a-z0-9][a-z0-9.-]{0,79}$');

  static String resolve(String? value) {
    final candidate = value?.trim() ?? '';
    return _modelId.hasMatch(candidate) ? candidate : defaultModel;
  }

  static String model(String key) {
    try {
      return resolve(FirebaseRemoteConfig.instance.getString(key));
    } on Exception {
      return defaultModel;
    }
  }

  static Future<void> refresh() async {
    try {
      final config = FirebaseRemoteConfig.instance;
      await config.setDefaults(defaults);
      await config.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 5),
          minimumFetchInterval: const Duration(hours: 1),
        ),
      );
      await config.fetchAndActivate();
    } on Exception catch (error) {
      debugPrint('AI model config refresh failed (${error.runtimeType}).');
    }
  }
}
