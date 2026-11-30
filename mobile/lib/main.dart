import 'dart:async';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'data/ai_model_config.dart';
import 'data/firebase_sync_service.dart';
import 'data/local_database.dart';
import 'data/native_ai_bridge.dart';
import 'data/spendpause_controller.dart';
import 'domain/models.dart';
import 'firebase_options.dart';
import 'ui/home_shell.dart';
import 'ui/onboarding_screen.dart';
import 'ui/spend_launch.dart';
import 'ui/spend_style.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SpendPauseApp.launch(load: _loadSpendPause));
}

Future<SpendPauseController> _loadSpendPause() async {
  var appCheckConfigured = false;
  // Initialize Firebase + App Check gracefully (local ledger continues to work offline).
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    unawaited(AiModelConfig.refresh());
    const useAppCheckDebug =
        kDebugMode || bool.fromEnvironment('SPENDPAUSE_APP_CHECK_DEBUG');
    const appCheckDebugToken = String.fromEnvironment(
      'SPENDPAUSE_APP_CHECK_DEBUG_TOKEN',
    );
    final androidDebugToken =
        kDebugMode && defaultTargetPlatform == TargetPlatform.android
        ? await const MethodChannel('com.spendpause.app/ai_logic')
              .invokeMethod<String>('getAndroidAppCheckDebugToken')
        : null;
    final iosDebugToken = appCheckDebugToken.isNotEmpty
        ? appCheckDebugToken
        : kDebugMode && defaultTargetPlatform == TargetPlatform.iOS
        ? await const MethodChannel('com.spendpause.app/ai_logic')
              .invokeMethod<String>('getIOSAppCheckDebugToken')
        : null;
    await FirebaseAppCheck.instance.activate(
      providerAndroid: kDebugMode
          ? AndroidDebugProvider(debugToken: androidDebugToken)
          : const AndroidPlayIntegrityProvider(),
      providerApple: useAppCheckDebug
          ? AppleDebugProvider(debugToken: iosDebugToken)
          : const AppleAppAttestProvider(),
    );
    appCheckConfigured = true;
  } catch (e) {
    debugPrint('Firebase/AppCheck initialization deferred (${e.runtimeType}).');
  }

  final db = await SpendPauseLocalDatabase.open();
  final controller = SpendPauseController(
    db: db,
    ai: NativeSpendPauseAiGateway(appCheckConfigured: appCheckConfigured),
    sync: FirebaseSpendPauseSyncGateway(),
  );
  try {
    await controller.load();
    await controller.evaluateAndScheduleNotifications();
    return controller;
  } catch (_) {
    await db.close();
    rethrow;
  }
}

class SpendPauseApp extends StatefulWidget {
  const SpendPauseApp({super.key, required this.controller})
    : assert(controller != null),
      load = null;

  const SpendPauseApp.launch({super.key, required this.load})
    : assert(load != null),
      controller = null;

  final SpendPauseController? controller;
  final Future<SpendPauseController> Function()? load;

  @override
  State<SpendPauseApp> createState() => _SpendPauseAppState();
}

class _SpendPauseAppState extends State<SpendPauseApp> {
  SpendPauseController? _loadedController;

  Future<SpendPauseController> _load() async {
    final controller = await widget.load!();
    if (mounted) setState(() => _loadedController = controller);
    return controller;
  }

  Widget _content(SpendPauseController controller) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => controller.onboardingComplete
        ? HomeShell(controller: controller)
        : OnboardingScreen(controller: controller),
  );

  @override
  Widget build(BuildContext context) {
    final appearanceController = widget.controller ?? _loadedController;
    return ListenableBuilder(
      listenable: Listenable.merge([appearanceController]),
      builder: (context, child) => MaterialApp(
        title: 'SpendPause',
        debugShowCheckedModeBanner: false,
        theme: spendTheme(Brightness.light),
        darkTheme: spendTheme(Brightness.dark),
        themeMode: switch (appearanceController?.appearance) {
          SpendAppearance.light => ThemeMode.light,
          SpendAppearance.dark => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        home: child,
      ),
      child: switch (widget.controller) {
        final controller? => _content(controller),
        null => SpendLaunch(load: _load, ready: _content),
      },
    );
  }
}
