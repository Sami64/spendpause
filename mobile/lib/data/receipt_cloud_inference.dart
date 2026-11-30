import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:firebase_ai/firebase_ai.dart';

Future<Map<String, dynamic>?> interpretReceiptPhotoInCloud(
  String imagePath,
  String fallbackCurrency,
  String modelName,
) async {
  final png = await _encodeReceiptPhoto(imagePath);
  if (png == null) return null;

  final model = FirebaseAI.googleAI().generativeModel(
    model: modelName,
    generationConfig: GenerationConfig(
      responseMimeType: 'application/json',
      responseSchema: Schema.object(
        properties: {
          'isReceipt': Schema.boolean(),
          'merchant': Schema.string(nullable: true),
          'amountMinor': Schema.integer(nullable: true),
          'currency': Schema.string(nullable: true),
          'suggestedCategory': Schema.string(nullable: true),
        },
      ),
    ),
  );
  final response = await model.generateContent([
    Content.multi([
      TextPart(
        'Read this receipt, checkout, price tag, or payment alert. Set isReceipt to false for '
        'unrelated images. Use the item or subscription name for a single '
        'purchase, otherwise the seller name. Ignore customer names, addresses '
        'and identifiers. Return null for uncertain fields. Use the amount '
        'paid, final total, or displayed price on a single price tag in integer minor units. Ignore subtotals, '
        'line-item prices and balances. Return a three-letter currency code. '
        'Use $fallbackCurrency only if the receipt gives no currency. '
        'Categorize using Groceries, Shopping, Transport, Dining, '
        'Bills & Utilities, Health, Entertainment, or Other.',
      ),
      InlineDataPart(
        'image/png',
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      ),
    ]),
  ]);
  final text = response.text;
  if (text == null) return null;
  final decoded = jsonDecode(text);
  return decoded is Map<String, dynamic> ? decoded : null;
}

Future<ByteData?> _encodeReceiptPhoto(String imagePath) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    await File(imagePath).readAsBytes(),
  );
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      const maxDimension = 2000;
      if (width <= maxDimension && height <= maxDimension) {
        return const ui.TargetImageSize();
      }
      return width >= height
          ? const ui.TargetImageSize(width: maxDimension)
          : const ui.TargetImageSize(height: maxDimension);
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      return await image.toByteData(format: ui.ImageByteFormat.png);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
