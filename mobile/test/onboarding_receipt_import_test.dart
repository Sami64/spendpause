import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/main.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

class _OnboardingReceiptTestAiGateway extends NativeSpendPauseAiGateway {
  _OnboardingReceiptTestAiGateway() : super(enableFlutterCloudGrounding: false);

  @override
  Future<NativeAiDiagnostics> getDiagnostics() async =>
      const NativeAiDiagnostics(
        platform: 'ios',
        localModelAvailable: true,
        localModelDescription: 'Apple Foundation Models',
        appCheckReady: true,
      );
}

void main() {
  sqfliteFfiInit();

  testWidgets(
    'Onboarding offers optional receipt import, queues valid draft for Home review, and rejects non-receipts cleanly',
    (tester) async {
      late SpendPauseLocalDatabase db;
      late SpendPauseController controller;

      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('spendpause_ob_rx_');
        db = await SpendPauseLocalDatabase.open(
          customPath: '${dir.path}/ob.db',
          factory: databaseFactoryFfi,
        );
        controller = SpendPauseController(
          db: db,
          ai: _OnboardingReceiptTestAiGateway(),
          sync: NoopSyncGateway(),
        );
        await controller.load();
      });

      await tester.pumpWidget(SpendPauseApp(controller: controller));
      await tester.pumpAndSettle();

      Future<void> reach(Finder finder) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            180,
            scrollable: find.byType(Scrollable).first,
          );
        } else {
          await tester.ensureVisible(finder);
        }
        await tester.pumpAndSettle();
      }

      Future<void> waitFor(bool Function() ready) async {
        for (var i = 0; i < 160 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 16)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(ready(), isTrue);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const Key('onboarding_continue_local')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding_account_continue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding_theme_continue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding_ai_continue')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('onboarding_bank_field')), '700');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();

      final importBtn = find.byKey(const Key('onboarding_import_receipt_btn'));
      await reach(importBtn);
      expect(find.text('Import a receipt (optional)'), findsOneWidget);

      // Non-receipt text shows error cleanly without queuing a draft.
      await tester.tap(importBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paste receipt text'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('receipt_paste_field')),
        'hello there no receipt here',
      );
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.runAsync(() => tester.tap(find.text('Read receipt')));
      await tester.pump();
      await waitFor(
        () => find
            .textContaining('Could not find an amount on that receipt')
            .evaluate()
            .isNotEmpty,
      );
      expect(controller.pendingDrafts, isEmpty);

      // Valid receipt queues draft while preserving GH₵700 balance until confirmed.
      await reach(importBtn);
      await tester.tap(importBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paste receipt text'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('receipt_paste_field')),
        'Receipt: GHS 80.00 at Makola Fresh Mart',
      );
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.runAsync(() => tester.tap(find.text('Read receipt')));
      await tester.pump();
      await waitFor(
        () => find
            .text('1 draft queued for review on Home')
            .evaluate()
            .isNotEmpty,
      );

      expect(controller.pendingDrafts.length, 1);

      final finish = find.byKey(const Key('onboarding_finish_btn'));
      await reach(finish);
      await tester.runAsync(() => tester.tap(finish));
      await waitFor(
        () => find.byKey(const Key('home_log_tx_btn')).evaluate().isNotEmpty,
      );

      expect(controller.primaryTrackedBalanceMinor, 70000);
      expect(find.byKey(const Key('pending_drafts_section')), findsOneWidget);
      expect(controller.pendingDrafts.single.merchant, isEmpty);
      expect(controller.pendingDrafts.single.amountMinor, 8000);

      await tester.runAsync(db.close);
    },
  );
}
