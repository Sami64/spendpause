import 'package:flutter/services.dart';

abstract class SpendPauseNotificationGateway {
  Future<bool> requestPermission();

  Future<void> showImmediate({
    required String id,
    required String title,
    required String body,
  });

  Future<void> scheduleAt({
    required String id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  });

  Future<void> cancel(String id);

  Future<void> cancelAll();
}

class MethodChannelNotificationGateway
    implements SpendPauseNotificationGateway {
  MethodChannelNotificationGateway({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('com.spendpause.app/notifications');

  final MethodChannel _channel;

  @override
  Future<bool> requestPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted ?? false;
    } catch (_) {
      return true; // Non-mobile test/desktop host fallback
    }
  }

  @override
  Future<void> showImmediate({
    required String id,
    required String title,
    required String body,
  }) async {
    try {
      await _channel.invokeMethod<void>('showNotification', {
        'id': id,
        'title': title,
        'body': body,
      });
    } catch (_) {
      // Ignore on unsupported desktop/test hosts
    }
  }

  @override
  Future<void> scheduleAt({
    required String id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  }) async {
    try {
      await _channel.invokeMethod<void>('scheduleNotification', {
        'id': id,
        'title': title,
        'body': body,
        'triggerAtMillis': scheduledAt.millisecondsSinceEpoch,
      });
    } catch (_) {
      // Ignore on unsupported desktop/test hosts
    }
  }

  @override
  Future<void> cancel(String id) async {
    try {
      await _channel.invokeMethod<void>('cancelNotification', {'id': id});
    } catch (_) {}
  }

  @override
  Future<void> cancelAll() async {
    try {
      await _channel.invokeMethod<void>('cancelAllNotifications');
    } catch (_) {}
  }
}

class NoopNotificationGateway implements SpendPauseNotificationGateway {
  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> showImmediate({
    required String id,
    required String title,
    required String body,
  }) async {}

  @override
  Future<void> scheduleAt({
    required String id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  }) async {}

  @override
  Future<void> cancel(String id) async {}

  @override
  Future<void> cancelAll() async {}
}
