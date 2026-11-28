import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show AppLifecycleState;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/data/notification_service.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';
import 'package:spendpause_mobile/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'Shared OCR text & non-receipt share validation via share channel',
    () async {
      const channel = MethodChannel('com.spendpause.app/ai_logic_share_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'interpretPrivateReceiptLocalOnly') {
              final rawText = call.arguments['rawText'] as String?;
              return <String, dynamic>{
                'extractedText': rawText ?? '',
                'inferenceSource': 'MANUAL',
              };
            }
            if (call.method == 'consumePendingSharedContent') {
              return <String, dynamic>{
                'text': 'Debit Alert: GHS 80.00 spent at Makola Fresh Mart on 2026-11-21 via Bank Card. Ref: TXN-882104.',
                'imagePath': null,
              };
            }
            return null;
          });

      final gateway = NativeSpendPauseAiGateway(
        channel: channel,
        enableFlutterCloudGrounding: false,
      );

      final shared = await gateway.consumePendingSharedContent();
      expect(shared, isNotNull);
      expect(shared!.text, contains('Makola Fresh Mart'));

      // Valid multi-line OCR shared from iOS ShareExtension summarizes cleanly
      final validDraft = await gateway.interpretPrivateReceipt(
        sourceChannel: 'share',
        rawText: '9:41\n5G\nReceipt\nMakola Fresh Mart\n2026-11-21\nTotal: GHS 80.00\nRef: TXN-882104',
      );
      expect(validDraft.errorMessage, isNull);
      expect(validDraft.amountMinor, 8000);
      expect(validDraft.rawSnippet, contains('GHS 80.00'));
      expect(validDraft.rawSnippet, isNot(contains('9:41')));

      // Non-receipt shared text produces clear validation error
      final invalidDraft = await gateway.interpretPrivateReceipt(
        sourceChannel: 'share',
        rawText: 'Hey are we still meeting for lunch later?',
      );
      expect(invalidDraft.errorMessage, isNotNull);
      expect(invalidDraft.amountMinor, 0);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  testWidgets('HomeShell consumes shared content on cold start and resume', (
    tester,
  ) async {
    const channel = MethodChannel('com.spendpause.app/ai_logic_share_ui');
    var sharedPayload = 'Debit Alert: GHS 80.00 spent at Makola Fresh Mart';
    var pendingCount = 1;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'consumePendingSharedContent') {
            if (pendingCount > 0) {
              pendingCount -= 1;
              return <String, dynamic>{
                'text': sharedPayload,
                'imagePath': null,
              };
            }
            return <String, dynamic>{'text': null, 'imagePath': null};
          }
          if (call.method == 'interpretPrivateReceiptLocalOnly') {
            return <String, dynamic>{
              'extractedText': call.arguments['rawText'],
              'inferenceSource': 'MANUAL',
            };
          }
          return null;
        });

    late SpendPauseLocalDatabase db;
    late SpendPauseController controller;
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('spendpause_share_ui_');
      db = await SpendPauseLocalDatabase.open(
        customPath: '${dir.path}/share_ui.db',
        factory: databaseFactoryFfi,
      );
      controller = SpendPauseController(
        db: db,
        ai: NativeSpendPauseAiGateway(
          channel: channel,
          enableFlutterCloudGrounding: false,
        ),
        sync: NoopSyncGateway(),
        notifications: NoopNotificationGateway(),
      );
      await controller.load();
      await controller.completeOnboarding(
        openingAccounts: [
          AccountRecord(
            id: 'acc_bank',
            name: 'Bank',
            type: AccountType.bank,
            currency: 'GHS',
            openingBalanceMinor: 70000,
            createdAt: DateTime(2026, 11, 21),
          ),
        ],
      );
    });

    Future<void> waitForAmount(String amount) async {
      final field = find.text(amount);
      for (var i = 0; i < 160 && field.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 16)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(field, findsOneWidget);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(SpendPauseApp(controller: controller));
    await waitForAmount('80.00');

    // Auto-opened LogTransactionScreen with shared Makola Fresh Mart 80.00 draft
    expect(find.text('New transaction'), findsOneWidget);
    expect(find.text('Makola Fresh Mart'), findsWidgets);
    expect(find.text('80.00'), findsOneWidget);

    // Return to Home, simulate second share arriving when app resumes
    await tester.pageBack();
    await tester.pumpAndSettle();
    sharedPayload = 'Debit Alert: GHS 45.00 spent at Osu Market';
    pendingCount = 1;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await waitForAmount('45.00');

    expect(find.text('New transaction'), findsOneWidget);
    expect(find.text('Osu Market'), findsWidgets);
    expect(find.text('45.00'), findsOneWidget);

    await tester.runAsync(() => db.close());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
