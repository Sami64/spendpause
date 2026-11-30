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
    'Real entry controls lead to the synced balance and paused purchase',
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

      Future<void> enter(Key key, String value) async {
        final field = find.byKey(key);
        await reach(field);
        await tester.enterText(field, value);
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
      }

      expect(find.byKey(const Key('onboarding_sign_in')), findsNothing);
      expect(find.text('Choose your theme'), findsNothing);
      await tester.tap(find.byKey(const Key('onboarding_continue_local')));
      await tester.pumpAndSettle();
      expect(find.text('Your account'), findsOneWidget);

      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('onboarding_account_continue')));
      await tester.pumpAndSettle();
      expect(find.text('Choose your theme'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('onboarding_sign_in')));
      await tester.pumpAndSettle();
      final signIn = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Sign in'),
      );
      await tester.tap(signIn);
      await tester.pumpAndSettle();
      expect(find.text('Enter your email and password.'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Email'),
        'ama@spendpause.test',
      );
      final password = find.widgetWithText(TextField, 'Password');
      await tester.enterText(password, 'password123');
      expect(tester.widget<TextField>(password).obscureText, isTrue);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(tester.widget<TextField>(password).obscureText, isFalse);
      await tester.tap(find.byTooltip('Hide password'));
      await tester.pump();
      expect(tester.widget<TextField>(password).obscureText, isTrue);
      expect(
        tester.widget<TextField>(password).controller?.text,
        'password123',
      );
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.runAsync(() => tester.tap(signIn));
      await waitFor(() => find.text('Choose your theme').evaluate().isNotEmpty);
      expect(sync.currentEmail, 'ama@spendpause.test');
      expect(sync.lastPublishedSummary, isNull);

      await tester.runAsync(() => tester.tap(find.text('Dark')));
      await waitFor(
        () =>
            tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode ==
            ThemeMode.dark,
      );
      await tester.runAsync(controller.load);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );

      final themeContinue = find.byKey(const Key('onboarding_theme_continue'));
      await tester.tap(themeContinue);
      await tester.pumpAndSettle();
      expect(find.text('Ready to use'), findsOneWidget);
      final aiContinue = find.byKey(const Key('onboarding_ai_continue'));
      await tester.tap(aiContinue);
      await tester.pumpAndSettle();

      await enter(const Key('onboarding_bank_field'), '550');
      await enter(const Key('onboarding_momo_field'), '100');
      await enter(const Key('onboarding_cash_field'), '50');
      final currency = find.byKey(const Key('onboarding_currency'));
      await reach(currency);
      await tester.tap(currency);
      await tester.pumpAndSettle();
      expect(find.text('Ghana cedi'), findsOneWidget);
      await tester.tap(find.text('US dollar'));
      await tester.pumpAndSettle();
      expect(find.text(r'$700'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(aiContinue);
      await tester.pumpAndSettle();
      expect(find.text(r'$700'), findsOneWidget);

      await tester.tap(currency);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ghana cedi'));
      await tester.pumpAndSettle();
      expect(find.text('GH₵700'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final finish = find.byKey(const Key('onboarding_finish_btn'));
      await reach(finish);
      await tester.runAsync(() => tester.tap(finish));
      await waitFor(
        () => find.byKey(const Key('home_log_tx_btn')).evaluate().isNotEmpty,
      );
      expect(find.text('GH₵\u00a0700'), findsOneWidget);
      expect(controller.primaryTrackedBalanceMinor, 70000);

      await tester.tap(find.byKey(const Key('home_log_tx_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use a receipt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paste receipt text'));
      await tester.pumpAndSettle();
      final receiptText = find.byKey(const Key('receipt_paste_field'));
      await tester.enterText(
        receiptText,
        'Receipt: GHS 80.00 at Makola Fresh Mart',
      );
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      final draftButton = find.text('Read receipt');
      await reach(draftButton);
      await tester.runAsync(() => tester.tap(draftButton));
      await tester.pump();
      final amountField = find.byKey(const Key('draft_amount_field'));
      await waitFor(
        () =>
            amountField.evaluate().isNotEmpty &&
            tester.widget<TextField>(amountField).controller!.text == '80.00',
      );
      final draftSource = find.byKey(const Key('draft_source_badge'));
      await reach(draftSource);
      expect(find.text('On-device AI · Gemini Nano 4 Preview'), findsOneWidget);

      final confirm = find.byKey(const Key('confirm_transaction_btn'));
      await reach(confirm);
      await tester.runAsync(() => tester.tap(confirm));
      await waitFor(() => find.text('GH₵\u00a0620').evaluate().isNotEmpty);
      expect(find.text('GH₵\u00a0620'), findsOneWidget);

      await tester.runAsync(() => controller.setSharingEnabled(true));
      expect(sync.lastPublishedSummary!['sharingEnabled'], isTrue);
      expect(sync.lastPublishedSummary!['trackedBalanceMinor'], 62000);
      expect(sync.lastPublishedSummary!.containsKey('accounts'), isFalse);
      expect(sync.lastPublishedSummary!.containsKey('transactions'), isFalse);

      await tester.tap(find.byKey(const Key('home_check_purchase_btn')));
      await tester.pumpAndSettle();
      await enter(const Key('check_product_field'), 'Wireless earbuds');
      await enter(const Key('check_amount_field'), '100');
      expect(
        find.text('On-device first · Cloud fallback allowed'),
        findsOneWidget,
      );
      final preview = find.byKey(const Key('run_purchase_check_btn'));
      await reach(preview);
      await tester.runAsync(() => tester.tap(preview));
      await tester.pump();
      await waitFor(() => find.text('Check price').evaluate().isNotEmpty);

      await reach(find.byKey(const Key('projected_after_purchase_text')));
      expect(find.text('GH₵520 after purchase'), findsOneWidget);
      expect(find.text('On-device AI'), findsOneWidget);
      expect(
        find.text('Gemini Nano 4 Preview · Firebase AI Logic'),
        findsOneWidget,
      );

      final pause = find.byKey(const Key('wait_24h_btn'));
      await reach(pause);
      await tester.runAsync(() => tester.tap(pause));
      await waitFor(() => sync.remotePaused.isNotEmpty);
      expect(sync.remotePaused.length, 1);
      expect(controller.primaryTrackedBalanceMinor, 62000);

      final alternatives = find.byKey(const Key('find_cheaper_btn'));
      await reach(alternatives);
      await tester.runAsync(() => tester.tap(alternatives));
      await tester.pump();
      await waitFor(
        () => find.text('Look for a lower price').evaluate().isNotEmpty,
      );
      await reach(find.text('Online search'));
      expect(find.text('Online search'), findsOneWidget);

      await tester.runAsync(() => controller.setSharingEnabled(false));
      expect(sync.lastPublishedSummary!['sharingEnabled'], isFalse);
      expect(sync.lastPublishedSummary!['trackedBalanceMinor'], isNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Budget').last);
      await tester.pumpAndSettle();
      for (final action in ['Add bill', 'Add limit']) {
        final add = find.text(action);
        await reach(add);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('Budget settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Payday'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '28');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      final savePayday = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(savePayday).onPressed, isNotNull);
      await tester.runAsync(() => tester.tap(savePayday));
      await waitFor(
        () => find.text('Day 28 of each month').evaluate().isNotEmpty,
      );
      expect(controller.paydayDayOfMonth, 28);
      await tester.runAsync(db.close);
    },
  );
}
