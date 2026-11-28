import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';
import 'package:spendpause_mobile/main.dart';

import 'checkpoint2_mobile_actions_test.dart';

void main() {
  sqfliteFfiInit();

  testWidgets(
    'Pending drafts queue: shows unconfirmed drafts on Home & Transactions, allows Review & confirm and Discard',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> waitUntil(bool Function() ready) async {
        for (var i = 0; i < 160 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 16)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(ready(), isTrue);
        await tester.pumpAndSettle();
      }

      late SpendPauseLocalDatabase db;
      late SpendPauseController controller;

      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('spendpause_drafts_');
        db = await SpendPauseLocalDatabase.open(
          customPath: '${dir.path}/drafts.db',
          factory: databaseFactoryFfi,
        );
        controller = SpendPauseController(
          db: db,
          ai: FakeVerifiedNativeAiGateway(),
          sync: NoopSyncGateway(),
        );
        await controller.load();
        await controller.completeOnboarding(
          openingAccounts: [
            AccountRecord(
              id: 'acc_bank',
              name: 'Bank',
              type: AccountType.bank,
              currency: 'GHS',
              openingBalanceMinor: 55000,
              createdAt: DateTime(2026, 11, 21),
            ),
            AccountRecord(
              id: 'acc_momo',
              name: 'MoMo',
              type: AccountType.momo,
              currency: 'GHS',
              openingBalanceMinor: 15000,
              createdAt: DateTime(2026, 11, 21),
            ),
          ],
        );
      });

      await tester.pumpWidget(SpendPauseApp(controller: controller));
      await tester.pumpAndSettle();

      // Initially no pending drafts section is shown
      expect(find.byKey(const Key('pending_drafts_section')), findsNothing);
      expect(find.text('GH₵\u00a0700'), findsOneWidget);

      // Create an unconfirmed draft and leave it queued
      late ReceiptDraft draft1;
      await tester.runAsync(() async {
        draft1 = await controller.createDraftFromLocalInput(
          sourceChannel: 'sms',
          rawText: 'Debit Alert: GHS 80.00 spent at Makola Fresh Mart',
        );
      });
      await tester.pumpAndSettle();

      // Home displays pending draft without changing GH₵700 balance
      expect(find.text('GH₵\u00a0700'), findsOneWidget);
      expect(find.byKey(const Key('pending_drafts_section')), findsOneWidget);
      expect(find.text('Receipt drafts (1)'), findsOneWidget);
      expect(
        find.byKey(Key('pending_draft_card_${draft1.id}')),
        findsOneWidget,
      );

      // Transactions tab also shows the pending draft above confirmed history
      await tester.tap(find.text('Activity'));
      await tester.pumpAndSettle();
      expect(find.text('Receipt drafts (1)'), findsOneWidget);

      // Tap Review & confirm -> opens LogTransactionScreen pre-filled
      await tester.tap(find.byKey(Key('review_draft_${draft1.id}')));
      await tester.pumpAndSettle();

      expect(find.text('Makola Fresh Mart'), findsWidgets);
      expect(find.text('80.00'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('confirm_transaction_btn')),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final save = find.byKey(const Key('confirm_transaction_btn'));
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      await tester.runAsync(() => tester.tap(save));
      await waitUntil(() => find.text('New transaction').evaluate().isEmpty);

      // Confirmed transaction appears and pending draft clears
      expect(find.byKey(const Key('pending_drafts_section')), findsNothing);
      expect(find.text('New transaction'), findsNothing);
      expect(find.text('Makola Fresh Mart'), findsOneWidget);

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('GH₵\u00a0620'), findsOneWidget);
      expect(find.byKey(const Key('pending_drafts_section')), findsNothing);

      // Create another draft and test Discard
      late ReceiptDraft draft2;
      await tester.runAsync(() async {
        draft2 = await controller.createDraftFromLocalInput(
          sourceChannel: 'camera',
          rawText: 'Debit Alert: GHS 40.00 spent at Osu Shop',
        );
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(Key('pending_draft_card_${draft2.id}')),
        findsOneWidget,
      );

      final discard = find.byKey(Key('discard_draft_${draft2.id}'));
      await tester.ensureVisible(discard);
      await tester.pumpAndSettle();
      await tester.runAsync(() => tester.tap(discard));
      await waitUntil(
        () =>
            find.byKey(const Key('pending_drafts_section')).evaluate().isEmpty,
      );

      expect(controller.pendingDrafts, isEmpty);
      expect(find.byKey(const Key('pending_drafts_section')), findsNothing);

      await tester.runAsync(() => db.close());
    },
  );
}
