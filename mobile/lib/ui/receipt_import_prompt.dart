import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import 'spend_style.dart';

enum _ReceiptImportOption { camera, gallery, text }

/// Outcome returned after prompting the user to scan, screenshot, or paste a receipt.
class ReceiptImportOutcome {
  const ReceiptImportOutcome({this.draft, this.imagePath, this.errorMessage});

  final ReceiptDraft? draft;
  final String? imagePath;
  final String? errorMessage;
}

/// Prompts for a receipt and queues valid drafts via [controller].
/// Returns `null` if the user cancels before running interpretation.
Future<ReceiptImportOutcome?> promptAndCreateReceiptDraft(
  BuildContext context, {
  required SpendPauseController controller,
  TextEditingController? pasteController,
  String? fallbackCurrency,
  VoidCallback? onProcessingStart,
}) async {
  final option = await showSpendOptions<_ReceiptImportOption>(
    context,
    title: 'Use a receipt',
    detail: 'Receipt photos use cloud AI only with your permission.',
    options: const [
      (
        value: _ReceiptImportOption.camera,
        label: 'Scan receipt',
        icon: Icons.camera_alt_outlined,
      ),
      (
        value: _ReceiptImportOption.gallery,
        label: 'Pick a screenshot',
        icon: Icons.photo_library_outlined,
      ),
      (
        value: _ReceiptImportOption.text,
        label: 'Paste receipt text',
        icon: Icons.content_paste_outlined,
      ),
    ],
  );
  if (!context.mounted || option == null) return null;

  switch (option) {
    case _ReceiptImportOption.camera:
      return _pickAndInterpretImage(
        context,
        controller: controller,
        source: ImageSource.camera,
        fallbackCurrency: fallbackCurrency,
        onProcessingStart: onProcessingStart,
      );
    case _ReceiptImportOption.gallery:
      return _pickAndInterpretImage(
        context,
        controller: controller,
        source: ImageSource.gallery,
        fallbackCurrency: fallbackCurrency,
        onProcessingStart: onProcessingStart,
      );
    case _ReceiptImportOption.text:
      final rawText = await showDialog<String>(
        context: context,
        builder: (_) =>
            _ReceiptPasteDialog(externalController: pasteController),
      );
      if (rawText == null || rawText.trim().isEmpty) return null;

      onProcessingStart?.call();
      try {
        final draft = await controller.createDraftFromLocalInput(
          sourceChannel: 'sms',
          rawText: rawText,
          fallbackCurrency: fallbackCurrency,
        );
        return ReceiptImportOutcome(draft: draft);
      } catch (_) {
        return const ReceiptImportOutcome(
          errorMessage: 'Couldn’t read this receipt. Enter the details below.',
        );
      }
  }
}

Future<ReceiptImportOutcome?> _pickAndInterpretImage(
  BuildContext context, {
  required SpendPauseController controller,
  required ImageSource source,
  String? fallbackCurrency,
  VoidCallback? onProcessingStart,
}) async {
  final XFile? file;
  try {
    file = await ImagePicker().pickImage(source: source, imageQuality: 85);
  } catch (_) {
    return const ReceiptImportOutcome(
      errorMessage: 'Couldn’t open the photo. Enter the details below.',
    );
  }
  if (file == null || !context.mounted) return null;
  try {
    final draft = await interpretReceiptPhoto(
      context,
      controller: controller,
      sourceChannel: 'camera',
      imagePath: file.path,
      fallbackCurrency: fallbackCurrency,
      onProcessingStart: onProcessingStart,
    );
    return draft == null
        ? null
        : ReceiptImportOutcome(draft: draft, imagePath: file.path);
  } catch (_) {
    return const ReceiptImportOutcome(
      errorMessage: 'Couldn’t read this receipt. Enter the details below.',
    );
  }
}

Future<ReceiptDraft?> interpretReceiptPhoto(
  BuildContext context, {
  required SpendPauseController controller,
  required String sourceChannel,
  required String imagePath,
  String? rawText,
  String? fallbackCurrency,
  VoidCallback? onProcessingStart,
}) async {
  final allowCloud = await _chooseReceiptPhotoMode(context);
  if (allowCloud == null || !context.mounted) return null;

  onProcessingStart?.call();
  final draft = await controller.createDraftFromLocalInput(
    sourceChannel: sourceChannel,
    rawText: rawText,
    imagePath: imagePath,
    allowPhotoCloudFallback: allowCloud,
    fallbackCurrency: fallbackCurrency,
  );
  final error = draft.errorMessage;
  if (!context.mounted ||
      allowCloud ||
      error == null ||
      draft.amountMinor > 0) {
    return draft;
  }

  final retry = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(error),
      content: const Text(
        'Cloud Gemini can try the same photo. This sends the image, '
        'which may include billing details, off your device.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Enter manually'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Retry with cloud AI'),
        ),
      ],
    ),
  );
  if (retry != true || !context.mounted) return draft;

  return controller.createDraftFromLocalInput(
    sourceChannel: sourceChannel,
    rawText: rawText,
    imagePath: imagePath,
    allowPhotoCloudFallback: true,
    retryPhotoInCloud: true,
    fallbackCurrency: fallbackCurrency,
  );
}

/// Permission applies to this photo only. Dismissing the dialog cancels the scan.
Future<bool?> _chooseReceiptPhotoMode(BuildContext context) {
  final isApple = defaultTargetPlatform == TargetPlatform.iOS;
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Read receipt photo'),
      content: Text(
        isApple
            ? 'Apple’s on-device model reads text. Cloud Gemini can read this photo if you allow it. The image may include billing details.'
            : 'SpendPause tries Gemini Nano on this device first. If it can’t read the photo, you can let cloud Gemini process it. The image may include billing details.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, isApple ? null : false),
          child: Text(isApple ? 'Cancel' : 'On-device only'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(isApple ? 'Use cloud AI' : 'Allow cloud fallback'),
        ),
      ],
    ),
  );
}

class _ReceiptPasteDialog extends StatefulWidget {
  const _ReceiptPasteDialog({this.externalController});

  final TextEditingController? externalController;

  @override
  State<_ReceiptPasteDialog> createState() => _ReceiptPasteDialogState();
}

class _ReceiptPasteDialogState extends State<_ReceiptPasteDialog> {
  TextEditingController? _ownedController;

  TextEditingController get _controller =>
      widget.externalController ??
      (_ownedController ??= TextEditingController());

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Paste receipt text'),
    scrollable: true,
    content: TextField(
      key: const Key('receipt_paste_field'),
      controller: _controller,
      minLines: 3,
      maxLines: 5,
      decoration: const InputDecoration(
        labelText: 'SMS, MoMo, or email receipt',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: const Text('Read receipt'),
      ),
    ],
  );
}
