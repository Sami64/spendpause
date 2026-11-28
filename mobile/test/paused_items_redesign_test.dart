import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';
import 'package:spendpause_mobile/ui/home_shell.dart';
import 'package:spendpause_mobile/ui/paused_items_screen.dart';
import 'package:spendpause_mobile/ui/spend_style.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'checkpoint2_mobile_actions_test.dart' show FakeVerifiedNativeAiGateway;

void main() {
  sqfliteFfiInit();

  test('extractPrimaryCategoryLabel, countdown, and price formatting helpers', () {
    expect(
      extractPrimaryCategoryLabel(
        'Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other',
      ),
      'GROCERIES',
    );
    expect(extractPrimaryCategoryLabel('Audio|Electronics'), 'AUDIO');
    expect(extractPrimaryCategoryLabel('  Shopping  '), 'SHOPPING');
    expect(extractPrimaryCategoryLabel('   '), 'PURCHASE');

    final base = DateTime(2026, 11, 28, 12, 0);
    expect(
      formatPauseCountdown(
        base.add(const Duration(hours: 23, minutes: 14)),
        base,
      ),
      '23h 14m left',
    );
    expect(
      formatPauseCountdown(base.add(const Duration(minutes: 45)), base),
      '45m left',
    );
    expect(
      formatPauseCountdown(base.subtract(const Duration(minutes: 1)), base),
      'Ready to decide',
    );
    expect(formatPausedPrice(215, 'GHS'), 'GH₵ 2.15');
  });

  testWidgets(
    'Paused screen redesign removes engineering internals, filters cleanly, opens spring overflow sheet, and uses frosted bottom bar',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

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

      late SpendPauseLocalDatabase db;
      late SpendPauseController controller;

      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('spendpause_paused_');
        db = await SpendPauseLocalDatabase.open(
          customPath: '${dir.path}/paused.db',
          factory: databaseFactoryFfi,
        );
        controller = SpendPauseController(
          db: db,
          ai: FakeVerifiedNativeAiGateway(),
          sync: NoopSyncGateway(),
        );
        await controller.completeOnboarding(openingAccounts: const []);
        await controller.setAppearance(SpendAppearance.dark);

        final now = DateTime.now();
        await db.upsertPausedItem(
          PausedPurchase(
            id: 'p_wait',
            ownerUid: 'u1',
            title: 'Studio Lite Wireless Earbuds with ANC Case',
            merchant: 'SpendPause Market',
            amountMinor: 215,
            currency: 'GHS',
            category: 'Shopping|Audio|Electronics',
            status: PausedItemStatus.waiting,
            sourceClient: 'chrome',
            inferenceSource: InferenceSource.onDevice,
            createdAt: now,
            remindAt: now.add(const Duration(hours: 23, minutes: 15)),
            updatedAt: now,
          ),
        );
        await db.upsertPausedItem(
          PausedPurchase(
            id: 'p_bought',
            ownerUid: 'u1',
            title: 'Mechanical Keycap Set',
            merchant: 'KeyHub',
            amountMinor: 12000,
            currency: 'GHS',
            category: 'Audio|Accessories',
            status: PausedItemStatus.bought,
            sourceClient: 'mobile',
            inferenceSource: InferenceSource.inCloud,
            createdAt: now.subtract(const Duration(days: 2)),
            remindAt: now.subtract(const Duration(days: 1)),
            updatedAt: now.subtract(const Duration(hours: 12)),
          ),
        );
        await controller.load();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: spendTheme(Brightness.light),
          darkTheme: spendTheme(Brightness.dark),
          themeMode: ThemeMode.dark,
          home: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => HomeShell(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Frosted bottom navigation bar is active in HomeShell.
      expect(find.byType(BackdropFilter), findsOneWidget);

      await tester.tap(find.text('Paused'));
      await tester.pumpAndSettle();

      // Engineering internals are completely absent.
      expect(find.textContaining('On-device AI'), findsNothing);
      expect(find.textContaining('Cloud fallback'), findsNothing);
      expect(find.textContaining('From Chrome'), findsNothing);
      expect(find.textContaining('From the app'), findsNothing);

      // Clean category pill, spaced mint price, countdown pill, and streamlined actions.
      expect(find.text('SHOPPING'), findsOneWidget);
      expect(find.text('AUDIO'), findsOneWidget);
      expect(find.text('GH₵ 2.15'), findsOneWidget);
      expect(find.textContaining('23h'), findsOneWidget);
      expect(find.text('Mark as bought'), findsOneWidget);
      expect(find.byKey(const Key('paused_overflow_p_wait')), findsOneWidget);
      expect(find.byKey(const Key('paused_search_p_wait')), findsOneWidget);

      // Segmented filter: Waiting vs Bought.
      await tester.tap(find.text('Waiting'));
      await tester.pumpAndSettle();
      expect(
        find.text('Studio Lite Wireless Earbuds with ANC Case'),
        findsOneWidget,
      );
      expect(find.text('Mechanical Keycap Set'), findsNothing);

      await tester.tap(find.text('Bought').first);
      await tester.pumpAndSettle();
      expect(find.text('Mechanical Keycap Set'), findsOneWidget);
      expect(
        find.text('Studio Lite Wireless Earbuds with ANC Case'),
        findsNothing,
      );

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();

      // Overflow sheet actions -> Set aside funds.
      await tester.tap(find.byKey(const Key('paused_overflow_p_wait')));
      await tester.pumpAndSettle();
      expect(find.text('Set aside funds'), findsOneWidget);
      expect(find.text('Dismiss item'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sheet_set_aside_p_wait')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('set_aside_amount_field')),
        '50',
      );
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => tester.tap(find.byKey(const Key('save_set_aside_btn'))),
      );
      await tester.pump();
      await waitFor(
        () => find.textContaining('GH₵ 50 set aside').evaluate().isNotEmpty,
      );
      expect(find.textContaining('GH₵ 50 set aside'), findsOneWidget);

      // Inline "Look for a lower price" renders grounded alternatives.
      await tester.runAsync(
        () => tester.tap(find.byKey(const Key('paused_search_p_wait'))),
      );
      await tester.pump();
      await waitFor(() => find.text('Lower prices').evaluate().isNotEmpty);
      expect(find.text('Online search'), findsOneWidget);
      expect(find.text('Lower prices'), findsOneWidget);

      // Primary "Mark as bought" updates status cleanly.
      await tester.runAsync(
        () => tester.tap(find.byKey(const Key('paused_bought_p_wait'))),
      );
      await tester.pump();
      await waitFor(
        () => controller.pausedItems.every(
          (item) => item.status == PausedItemStatus.bought,
        ),
      );
      expect(find.text('Bought'), findsNWidgets(3));

      await tester.runAsync(db.close);
    },
  );
}
