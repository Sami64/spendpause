import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/domain/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('extractAmountFromReceiptText skips status bar time, dates, and balances', () {
    const ocrText = '''
01:33
5G
MTN MoMo
Payment made for GHS 80.00 to Makola Fresh Mart on 2026-11-27
Current Balance: GHS 420.00
Ref: TXN-882104
''';
    final parsed = NativeSpendPauseAiGateway.extractAmountFromReceiptText(
      ocrText,
      fallbackCurrency: 'GHS',
    );
    expect(parsed, isNotNull);
    expect(parsed!.amountMinor, 8000);
    expect(parsed.currency, 'GHS');
  });

  test('interpretPrivateReceipt uses native extractedText when Vision OCR returns MANUAL fallback', () async {
    const channel = MethodChannel('com.spendpause.app/test_ocr_fallback');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'interpretPrivateReceiptLocalOnly') {
        return <String, dynamic>{
          'extractedText': '01:33\nUber\nTrip Total\n\$24.50\nNov 27, 2026',
          'inferenceSource': 'MANUAL',
          'statusNote': 'Text read on-device with Apple Vision.',
        };
      }
      return null;
    });

    final gateway = NativeSpendPauseAiGateway(
      channel: channel,
      enableFlutterCloudGrounding: false,
    );
    final draft = await gateway.interpretPrivateReceipt(
      sourceChannel: 'camera',
      imagePath: '/tmp/screenshot.png',
      fallbackCurrency: 'GHS',
    );

    expect(draft.inferenceSource, InferenceSource.manual);
    expect(draft.amountMinor, 2450);
    expect(draft.currency, 'USD');
    expect(draft.merchant, 'Uber');
    expect(draft.suggestedCategory, 'Transport');
    expect(draft.rawSnippet, contains('USD 24.50'));
    expect(draft.rawSnippet, contains('Uber'));
    expect(draft.rawSnippet, isNot(contains('01:33')));
  });

  test('summarizeEssentialReceiptText formats noisy MoMo screenshot OCR into concise summary', () {
    const noisyOcr = '''
01:33
5G
88%
MTN MoMo
Debit Alert: GHS 80.00 spent at Makola Fresh Mart on 2026-11-21 via Bank Card. Ref: TXN-882104.
Current Balance: GHS 420.00
Done
''';
    final summary = NativeSpendPauseAiGateway.summarizeEssentialReceiptText(
      rawOcrText: noisyOcr,
      merchant: 'Makola Fresh Mart',
      amountMinor: 8000,
      currency: 'GHS',
    );
    expect(
      summary,
      'Debit Alert: GHS 80.00 spent at Makola Fresh Mart on 2026-11-21 via Bank Card. Ref: TXN-882104.',
    );
  });

  test('interpretPrivateReceipt sets clear error when screenshot has no readable text', () async {
    const channel = MethodChannel('com.spendpause.app/test_ocr_empty');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'interpretPrivateReceiptLocalOnly') {
        return <String, dynamic>{
          'extractedText': '',
          'inferenceSource': 'MANUAL',
          'statusNote': 'No readable text found in image.',
        };
      }
      return null;
    });

    final gateway = NativeSpendPauseAiGateway(
      channel: channel,
      enableFlutterCloudGrounding: false,
    );
    final draft = await gateway.interpretPrivateReceipt(
      sourceChannel: 'camera',
      imagePath: '/tmp/blank.png',
      fallbackCurrency: 'GHS',
    );

    expect(draft.errorMessage, contains('No readable text found'));
    expect(draft.amountMinor, 0);
    expect(draft.rawSnippet, isNull);
  });

  test('interpretPrivateReceipt sets clear error when screenshot is not a receipt or payment', () async {
    const channel = MethodChannel('com.spendpause.app/test_ocr_non_receipt');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'interpretPrivateReceiptLocalOnly') {
        return <String, dynamic>{
          'extractedText': '01:33\nHey are we still meeting at the park later?',
          'inferenceSource': 'MANUAL',
        };
      }
      return null;
    });

    final gateway = NativeSpendPauseAiGateway(
      channel: channel,
      enableFlutterCloudGrounding: false,
    );
    final draft = await gateway.interpretPrivateReceipt(
      sourceChannel: 'camera',
      imagePath: '/tmp/chat.png',
      fallbackCurrency: 'GHS',
    );

    expect(draft.errorMessage, contains('does not look like a receipt'));
    expect(draft.amountMinor, 0);
    expect(draft.merchant, isEmpty);
    expect(draft.rawSnippet, isNull);
  });
}
