import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'data/firebase_sync_service.dart';
import 'data/local_database.dart';
import 'data/native_ai_bridge.dart';
import 'data/spendpause_controller.dart';
import 'firebase_options.dart';
import 'ui/home_shell.dart';
import 'ui/onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase + App Check gracefully (local ledger continues to work offline).
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    await FirebaseAppCheck.instance.activate(
      providerAndroid: kDebugMode
          ? const AndroidDebugProvider()
          : const AndroidPlayIntegrityProvider(),
      providerApple: kDebugMode
          ? const AppleDebugProvider()
          : const AppleAppAttestProvider(),
    );
  } catch (e) {
    debugPrint('Firebase/AppCheck initialization deferred: $e');
  }

  final db = await SpendPauseLocalDatabase.open();
  final controller = SpendPauseController(
    db: db,
    ai: NativeSpendPauseAiGateway(),
    sync: FirebaseSpendPauseSyncGateway(),
  );
  await controller.load();
  await controller.evaluateAndScheduleNotifications();

  runApp(SpendPauseApp(controller: controller));
}

class SpendPauseApp extends StatelessWidget {
  const SpendPauseApp({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpendPause',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0F766E),
          brightness: Brightness.light,
        ),
      ),
      home: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          if (!controller.onboardingComplete) {
            return OnboardingScreen(controller: controller);
          }
          return HomeShell(controller: controller);
        },
      ),
    );
  }
}
