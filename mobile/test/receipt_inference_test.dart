import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:spendpause_mobile/data/native_ai_bridge.dart';
import 'package:spendpause_mobile/domain/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'extractAmountFromReceiptText skips status bar time, dates, and balances',
    () {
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
    },
  );

  test(
    'receipt photos run the local model first and ask before using cloud',
    () async {
      const channel = MethodChannel(
        'com.spendpause.app/test_receipt_inference',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      var localFields = <String, dynamic>{
        'inferenceSource': 'ON_DEVICE',
        'modelName': 'gemini-nano-4-preview',
        'merchant': 'X Premium',
        'amountMinor': 500,
        'currency': 'USD',
        'suggestedCategory': 'Entertainment',
      };
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'interpretPrivateReceiptLocalOnly');
        expect(call.arguments['imagePath'], '/tmp/receipt.png');
        expect(call.arguments['rawText'], isNull);
        calls.add('local');
        return localFields;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final gateway = NativeSpendPauseAiGateway(
        channel: channel,
        receiptCloudInference: (path, currency, model) async {
          expect(path, '/tmp/receipt.png');
          expect(model, NativeSpendPauseAiGateway.cloudModelName);
          calls.add('cloud');
          return {
            'isReceipt': true,
            'merchant': 'X Premium',
            'amountMinor': 500,
            'currency': 'USD',
          };
        },
      );

      final local = await gateway.interpretPrivateReceipt(
        sourceChannel: 'camera',
        imagePath: '/tmp/receipt.png',
        allowPhotoCloudFallback: true,
      );
      expect(calls, ['local']);
      expect(local.merchant, 'X Premium');
      expect(local.amountMinor, 500);
      expect(local.currency, 'USD');
      expect(local.inferenceLabel, 'On-device AI · Gemini Nano 4 Preview');

      calls.clear();
      final checkout = await gateway.checkPurchase(
        merchantName: 'Store',
        productTitle: 'Purchase check',
        visibleSummaryText: '',
        allowCloudFallback: true,
        imagePath: '/tmp/receipt.png',
      );
      expect(calls, ['local']);
      expect(checkout.productTitle, 'X Premium');
      expect(checkout.amountMinor, 500);

      final search = await gateway.findCheaperOptions(
        productTitle: 'Kumasi 03220',
        currency: 'USD',
        currentAmountMinor: 500,
      );
      expect(search.summaryText, isEmpty);
      expect(search.errorMessage, contains('Enter the item name'));
      expect(calls, ['local']);

      localFields = {
        'inferenceSource': 'MANUAL',
        'extractedText': r'X Premium $5.00',
        'amountMinor': 500,
      };
      calls.clear();
      final localOnly = await gateway.interpretPrivateReceipt(
        sourceChannel: 'camera',
        imagePath: '/tmp/receipt.png',
      );
      expect(calls, ['local']);
      expect(localOnly.amountMinor, 0);
      expect(localOnly.merchant, isEmpty);
      expect(localOnly.errorMessage, contains('On-device AI couldn’t read'));

      calls.clear();
      final cloud = await gateway.interpretPrivateReceipt(
        sourceChannel: 'share',
        imagePath: '/tmp/receipt.png',
        rawText: 'Private text is not part of the photo request.',
        allowPhotoCloudFallback: true,
      );
      expect(calls, ['local', 'cloud']);
      expect(cloud.merchant, 'X Premium');
      expect(cloud.amountMinor, 500);
      expect(cloud.inferenceLabel, 'Cloud fallback · gemini-3.5-flash-lite');

      localFields = {
        'inferenceSource': 'MANUAL',
        'localPhotoFailure': 'unavailable',
      };
      calls.clear();
      final unsupported = await gateway.interpretPrivateReceipt(
        sourceChannel: 'camera',
        imagePath: '/tmp/receipt.png',
        retryPhotoInCloud: true,
      );
      expect(calls, ['local']);
      expect(
        unsupported.errorMessage,
        'On-device AI isn’t available on this phone.',
      );

      calls.clear();
      final checkoutLocalOnly = await gateway.checkPurchase(
        merchantName: 'Store',
        productTitle: 'Purchase check',
        visibleSummaryText: '',
        allowCloudFallback: true,
        imagePath: '/tmp/receipt.png',
      );
      expect(calls, ['local']);
      expect(checkoutLocalOnly.needsManualTotal, isTrue);

      calls.clear();
      final checkoutCloudRetry = await gateway.checkPurchase(
        merchantName: 'Store',
        productTitle: 'Purchase check',
        visibleSummaryText: '',
        allowCloudFallback: false,
        imagePath: '/tmp/receipt.png',
        retryPhotoInCloud: true,
      );
      expect(calls, ['cloud']);
      expect(checkoutCloudRetry.productTitle, 'X Premium');
      expect(checkoutCloudRetry.amountMinor, 500);
      expect(checkoutCloudRetry.currency, 'USD');
      expect(
        checkoutCloudRetry.inferenceSource.purchaseCheckBadgeLabel,
        'Cloud fallback',
      );
      expect(
        checkoutCloudRetry.modelName,
        NativeSpendPauseAiGateway.cloudModelName,
      );

      calls.clear();
      final retried = await gateway.interpretPrivateReceipt(
        sourceChannel: 'camera',
        imagePath: '/tmp/receipt.png',
        allowPhotoCloudFallback: true,
        retryPhotoInCloud: true,
      );
      expect(calls, ['cloud']);
      expect(retried.sourceHash, unsupported.sourceHash);
      expect(retried.amountMinor, 500);

      localFields = {'inferenceSource': 'ON_DEVICE', 'isReceipt': false};
      calls.clear();
      final rejected = await gateway.interpretPrivateReceipt(
        sourceChannel: 'camera',
        imagePath: '/tmp/receipt.png',
        allowPhotoCloudFallback: true,
      );
      expect(calls, ['local']);
      expect(rejected.errorMessage, contains('does not look like a receipt'));
    },
  );
}
