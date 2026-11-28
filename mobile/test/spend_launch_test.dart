import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spendpause_mobile/data/firebase_sync_service.dart';
import 'package:spendpause_mobile/data/local_database.dart';
import 'package:spendpause_mobile/data/spendpause_controller.dart';
import 'package:spendpause_mobile/domain/models.dart';
import 'package:spendpause_mobile/main.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'checkpoint2_mobile_actions_test.dart' show FakeVerifiedNativeAiGateway;

void main() {
  sqfliteFfiInit();

  for (final reducedMotion in [false, true]) {
    testWidgets(
      'Launch hands off to onboarding, reduced motion: $reducedMotion',
      (tester) async {
        late SpendPauseLocalDatabase db;
        late SpendPauseController controller;
        await tester.runAsync(() async {
          db = await SpendPauseLocalDatabase.open(
            customPath: inMemoryDatabasePath,
            factory: databaseFactoryFfi,
          );
          controller = SpendPauseController(
            db: db,
            ai: FakeVerifiedNativeAiGateway(),
            sync: NoopSyncGateway(),
          );
          await db.setSetting('appearance', reducedMotion ? 'light' : 'dark');
          await controller.load();
        });

        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducedMotion);
        addTearDown(
          tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        const channel = MethodChannel('com.spendpause.app/launch');
        final nativeExit = Completer<void>();
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) => nativeExit.future);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await tester.pumpWidget(
          SpendPauseApp.launch(load: () async => controller),
        );
        final splash = find.byKey(const ValueKey('brand-splash'));
        if (reducedMotion) {
          await tester.pump();
          expect(splash, findsNothing);
        } else {
          expect(splash, findsOneWidget);
          final mark = find.byKey(const ValueKey('launch-mark-motion'));
          await tester.pump(const Duration(milliseconds: 160));
          expect(tester.widget<ScaleTransition>(mark).scale.value, 1.0);
          nativeExit.complete();
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 160));
          expect(
            tester.widget<ScaleTransition>(mark).scale.value,
            greaterThan(1.0),
          );
          await tester.pumpAndSettle();
          expect(splash, findsNothing);
        }

        expect(find.text('Get started'), findsOneWidget);
        expect(
          controller.appearance,
          reducedMotion ? SpendAppearance.light : SpendAppearance.dark,
        );
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          reducedMotion ? ThemeMode.light : ThemeMode.dark,
        );
        expect(find.byType(TextField), findsNothing);
        await tester.runAsync(db.close);
      },
    );
  }
}
