import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/notification_service.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';
import 'package:spendpause_mobile/ui/bills_limits_screen.dart';

import 'checkpoint2_mobile_actions_test.dart';

class RecordingNotificationGateway implements SpendPauseNotificationGateway {
  bool permissionGranted = true;
  final List<({String id, String title, String body})> shown = [];
  final List<({String id, String title, String body, DateTime scheduledAt})>
      scheduled = [];
  final List<String> cancelledIds = [];
  int cancelAllCount = 0;

  @override
  Future<bool> requestPermission() async => permissionGranted;

  @override
  Future<void> showImmediate({
    required String id,
    required String title,
    required String body,
  }) async {
    shown.add((id: id, title: title, body: body));
  }

  @override
  Future<void> scheduleAt({
    required String id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  }) async {
    scheduled.add((
      id: id,
      title: title,
      body: body,
      scheduledAt: scheduledAt,
    ));
  }

  @override
  Future<void> cancel(String id) async {
    cancelledIds.add(id);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCount += 1;
  }
}

void main() {
  sqfliteFfiInit();

  test('Opt-in notifications: permission guard, 80%/100% category alerts, bill schedules/cancellation, and pause check-in', () async {
    final dir = await Directory.systemTemp.createTemp('spendpause_notif_');
    final db = await SpendPauseLocalDatabase.open(
      customPath: '${dir.path}/notif.db',
      factory: databaseFactoryFfi,
    );
    final notifications = RecordingNotificationGateway();
    final controller = SpendPauseController(
      db: db,
      ai: FakeVerifiedNativeAiGateway(),
      sync: NoopSyncGateway(),
      notifications: notifications,
    );
    await controller.load();

    final now = DateTime.now();
    await controller.completeOnboarding(
      openingAccounts: [
        AccountRecord(
          id: 'acc_bank',
          name: 'Bank',
          type: AccountType.bank,
          currency: 'GHS',
          openingBalanceMinor: 50000,
          createdAt: now,
        ),
      ],
      initialLimits: const [
        CategoryLimit(
          id: 'lim_shopping',
          category: 'Shopping',
          period: BudgetPeriod.monthly,
          limitMinor: 25000,
          currency: 'GHS',
        ),
      ],
    );

    // Permission denied keeps opt-in false
    notifications.permissionGranted = false;
    final deniedResult = await controller.setNotificationsOptIn(true);
    expect(deniedResult, isFalse);
    expect(controller.notificationsOptIn, isFalse);

    // While opted out, spending over threshold sends zero alerts
    await controller.saveTransaction(
      TransactionRecord(
        id: 'tx_1',
        type: TransactionType.expense,
        amountMinor: 21000, // 84% of 250.00
        currency: 'GHS',
        merchant: 'Mall',
        category: 'Shopping',
        occurredAt: now,
        accountId: 'acc_bank',
      ),
    );
    expect(notifications.shown, isEmpty);

    // Grant permission and opt in -> 80% threshold alert fires once
    notifications.permissionGranted = true;
    final grantedResult = await controller.setNotificationsOptIn(true);
    expect(grantedResult, isTrue);
    expect(controller.notificationsOptIn, isTrue);
    expect(notifications.shown.length, 1);
    expect(notifications.shown.first.title, 'Approaching Shopping limit');

    // Re-evaluating does not duplicate the same 80% alert
    await controller.evaluateAndScheduleNotifications();
    expect(notifications.shown.length, 1);

    // Exceeding limit fires 100%+ alert
    await controller.saveTransaction(
      TransactionRecord(
        id: 'tx_2',
        type: TransactionType.expense,
        amountMinor: 6000,
        currency: 'GHS',
        merchant: 'Electronics',
        category: 'Shopping',
        occurredAt: now,
        accountId: 'acc_bank',
      ),
    );
    expect(notifications.shown.last.title, 'Shopping limit exceeded');

    // Adding an upcoming bill due in 3 days schedules eve + due-day reminders
    final dueIn3Days = now.add(const Duration(days: 3));
    final futureBill = BillObligation(
      id: 'bill_ecg',
      title: 'ECG Prepaid',
      amountMinor: 12000,
      currency: 'GHS',
      dueDate: DateTime(dueIn3Days.year, dueIn3Days.month, dueIn3Days.day, 12, 0),
    );
    await controller.saveBill(futureBill);
    expect(notifications.scheduled.any((n) => n.id == 'bill_bill_ecg_eve'), isTrue);
    expect(notifications.scheduled.any((n) => n.id == 'bill_bill_ecg_due'), isTrue);

    // Marking bill paid cancels both reminders
    await controller.markBillPaid(bill: futureBill, accountId: 'acc_bank');
    expect(notifications.cancelledIds, containsAll(['bill_bill_ecg_eve', 'bill_bill_ecg_due']));

    // Pausing a purchase schedules 24h check-in; dismissing cancels it
    final paused = await controller.pausePurchase24h(
      title: 'Earbuds',
      merchant: 'Shop',
      amountMinor: 10000,
      currency: 'GHS',
      category: 'Shopping',
      inferenceSource: InferenceSource.onDevice,
    );
    expect(notifications.scheduled.any((n) => n.id == 'pause_${paused.id}'), isTrue);
    await controller.updatePausedItemStatus(
      item: paused,
      status: PausedItemStatus.dismissed,
    );
    expect(notifications.cancelledIds, contains('pause_${paused.id}'));

    // Opting out cancels all scheduled/delivered notifications
    await controller.setNotificationsOptIn(false);
    expect(controller.notificationsOptIn, isFalse);
    expect(notifications.cancelAllCount, 1);

    await db.close();
  });

  testWidgets('BillsLimitsScreen toggles notifications and sends test reminder', (tester) async {
    late SpendPauseLocalDatabase db;
    late RecordingNotificationGateway notifications;
    late SpendPauseController controller;

    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('spendpause_notif_ui_');
      db = await SpendPauseLocalDatabase.open(
        customPath: '${dir.path}/notif_ui.db',
        factory: databaseFactoryFfi,
      );
      notifications = RecordingNotificationGateway();
      controller = SpendPauseController(
        db: db,
        ai: FakeVerifiedNativeAiGateway(),
        sync: NoopSyncGateway(),
        notifications: notifications,
      );
      await controller.load();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => BillsLimitsScreen(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Budget settings'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('send_test_notification_btn')), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('notifications_opt_in_switch')));
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('send_test_notification_btn')), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('send_test_notification_btn')));
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();

    expect(notifications.shown.length, 1);
    expect(notifications.shown.first.title, 'SpendPause reminders active');

    await tester.runAsync(() => db.close());
  });
}
