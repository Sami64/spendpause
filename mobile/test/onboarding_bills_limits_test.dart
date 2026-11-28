import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/main.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'checkpoint2_mobile_actions_test.dart' show FakeVerifiedNativeAiGateway;

void main() {
  sqfliteFfiInit();

  testWidgets(
    'Onboarding offers None right now for bills plus optional upcoming bills and category limits',
    (tester) async {
      late SpendPauseLocalDatabase db;
      late SpendPauseController controller;

      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('spendpause_ob_bl_');
        db = await SpendPauseLocalDatabase.open(
          customPath: '${dir.path}/ob_bl.db',
          factory: databaseFactoryFfi,
        );
        controller = SpendPauseController(
          db: db,
          ai: FakeVerifiedNativeAiGateway(),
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

      final billsRow = find.byKey(const Key('onboarding_bills_row'));
      final limitsRow = find.byKey(const Key('onboarding_limits_row'));
      await reach(billsRow);
      expect(find.text('Upcoming bills'), findsOneWidget);
      expect(find.text('None right now'), findsOneWidget);
      expect(find.text('No limits yet'), findsOneWidget);

      // Add a bill, then verify explicit "None right now" option resets it, then add a bill again.
      await tester.tap(billsRow);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add bill'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('bill_title_field')), 'Internet');
      await tester.enterText(find.byKey(const Key('bill_amount_field')), '120');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_bill_btn')));
      await tester.pumpAndSettle();
      expect(find.text('1 bill · GH₵120'), findsOneWidget);

      await reach(billsRow);
      await tester.tap(billsRow);
      await tester.pumpAndSettle();
      await tester.tap(find.text('None right now'));
      await tester.pumpAndSettle();
      expect(find.text('1 bill · GH₵120'), findsNothing);

      await reach(billsRow);
      await tester.tap(billsRow);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add bill'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('bill_title_field')), 'Rent');
      await tester.enterText(find.byKey(const Key('bill_amount_field')), '300');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_bill_btn')));
      await tester.pumpAndSettle();
      expect(find.text('1 bill · GH₵300'), findsOneWidget);

      // Add optional category limit during onboarding.
      await reach(limitsRow);
      await tester.tap(limitsRow);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('limit_amount_field')), '250');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_limit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Shopping GH₵250'), findsOneWidget);

      // Set optional payday, verify clearing it works, then set Day 28.
      final paydayRow = find.byKey(const Key('onboarding_payday_row'));
      await reach(paydayRow);
      await tester.tap(paydayRow);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('payday_day_field')), '25');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_payday_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Day 25'), findsOneWidget);

      await reach(paydayRow);
      await tester.tap(paydayRow);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear payday'));
      await tester.pumpAndSettle();
      expect(find.text('Day 25'), findsNothing);

      await reach(paydayRow);
      await tester.tap(paydayRow);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('payday_day_field')), '28');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_payday_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Day 28'), findsOneWidget);

      final finish = find.byKey(const Key('onboarding_finish_btn'));
      await reach(finish);
      await tester.runAsync(() => tester.tap(finish));
      await waitFor(
        () => find.byKey(const Key('home_log_tx_btn')).evaluate().isNotEmpty,
      );

      expect(controller.primaryTrackedBalanceMinor, 70000);
      expect(controller.obligations.length, 1);
      expect(controller.obligations.first.title, 'Rent');
      expect(controller.obligations.first.amountMinor, 30000);
      expect(controller.categoryLimits.length, 1);
      expect(controller.categoryLimits.first.category, 'Shopping');
      expect(controller.categoryLimits.first.limitMinor, 25000);
      expect(controller.paydayDayOfMonth, 28);

      await tester.runAsync(db.close);
    },
  );
}
