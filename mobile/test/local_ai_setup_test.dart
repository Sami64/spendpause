import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/ui/local_ai_setup.dart';

void main() {
  testWidgets('Checks status before offering a download and shows progress', (
    tester,
  ) async {
    const channel = MethodChannel('test.spendpause/local-ai');
    final completion = Completer<void>();
    var status = 'downloadable';
    var starts = 0;
    var continued = false;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDiagnostics') {
        return {
          'platform': 'android',
          'localModelStatus': status,
          if (status == 'downloading') 'downloadProgress': 0.5,
        };
      }
      expect(call.method, 'downloadLocalModel');
      starts++;
      status = 'downloading';
      await completion.future;
      status = 'ready';
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocalAiSetup(
            ai: NativeSpendPauseAiGateway(channel: channel),
            onContinue: () => continued = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Download model'), findsOneWidget);
    expect(starts, 0);

    await tester.tap(find.text('Download model'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(starts, 1);
    expect(find.text('Downloading…'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );

    completion.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ready to use'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    expect(continued, isTrue);
  });
}
