import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/main.dart';

import 'checkpoint2_mobile_actions_test.dart';

void main() {
  sqfliteFfiInit();

  testWidgets(
    'Integrated UI flow: Onboarding GH₵700 -> Receipt GH₵80 -> GH₵620 -> Check GH₵100 -> GH₵520 -> Wait 24h -> Opt-in Sync & Revoke',
    (tester) async {
      late SpendPauseLocalDatabase db;
      late NoopSyncGateway sync;
      late SpendPauseController controller;

      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('spendpause_ui_');
        db = await SpendPauseLocalDatabase.open(
          customPath: '${dir.path}/ui.db',
          factory: databaseFactoryFfi,
        );
        sync = NoopSyncGateway();
        controller = SpendPauseController(
          db: db,
          ai: FakeVerifiedNativeAiGateway(),
          sync: sync,
        );
        await controller.load();
      });

      await tester.pumpWidget(SpendPauseApp(controller: controller));
      await tester.pumpAndSettle();

      // Step 1: Onboarding — Continue locally, keep GH₵550 Bank + GH₵100 MoMo + GH₵50 Cash, None right now for bills
      await tester.tap(find.byKey(const Key('onboarding_continue_local')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding_next_to_bills')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('onboarding_finish_btn')));
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();

      // Home shows GH₵700 tracked
      expect(find.text('GH₵700 tracked'), findsOneWidget);

      // Step 2: Log a transaction using GH₵80 fixture -> confirms to GH₵620 tracked
      await tester.tap(find.byKey(const Key('home_log_tx_btn')));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tester.tap(find.text('Load GH₵80 fixture'));
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('draft_source_badge')),
        200,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(find.text('Processed on this device'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('confirm_transaction_btn')));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();

      expect(find.text('GH₵620 tracked'), findsOneWidget);

      // Step 3: Sign in & opt in to sync -> verifies budgetSummary payload has GH₵620 (62000) and NO individual accounts/ledger
      await tester.runAsync(() async {
        await sync.signIn(email: 'ama@spendpause.test', password: 'password123');
        await controller.setSharingEnabled(true);
      });
      expect(sync.lastPublishedSummary, isNotNull);
      expect(sync.lastPublishedSummary!['sharingEnabled'], isTrue);
      expect(sync.lastPublishedSummary!['trackedBalanceMinor'], 62000);
      expect(sync.lastPublishedSummary!.containsKey('accounts'), isFalse);
      expect(sync.lastPublishedSummary!.containsKey('transactions'), isFalse);

      // Step 4: Check a purchase for GH₵100 -> shows GH₵520 after purchase & On-device AI -> Wait 24 hours preserves GH₵620
      await tester.tap(find.byKey(const Key('home_check_purchase_btn')));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tester.tap(find.text('GH₵100 fixture'));
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();

      expect(find.text('GH₵520 after purchase'), findsOneWidget);
      expect(find.text('On-device AI'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('wait_24h_btn')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('wait_24h_btn')));
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();

      expect(sync.remotePaused.length, 1);
      expect(controller.primaryTrackedBalanceMinor, 62000);

      // Step 5: Tap Find a cheaper option -> displays Online search badge & sources
      await tester.ensureVisible(find.byKey(const Key('find_cheaper_btn')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('find_cheaper_btn')));
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Online search'));
      expect(find.text('Online search'), findsOneWidget);

      // Step 6: Revoking sharing sets sharingEnabled=false and clears trackedBalanceMinor
      await tester.runAsync(() async {
        await controller.setSharingEnabled(false);
      });
      expect(sync.lastPublishedSummary!['sharingEnabled'], isFalse);
      expect(sync.lastPublishedSummary!['trackedBalanceMinor'], isNull);

      await tester.runAsync(() => db.close());
    },
  );
}
