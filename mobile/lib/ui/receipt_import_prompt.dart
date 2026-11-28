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

/// Prompts the user to import a receipt locally and queues valid drafts via [controller].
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
        controller: controller,
        source: ImageSource.camera,
        fallbackCurrency: fallbackCurrency,
        onProcessingStart: onProcessingStart,
      );
    case _ReceiptImportOption.gallery:
      return _pickAndInterpretImage(
        controller: controller,
        source: ImageSource.gallery,
        fallbackCurrency: fallbackCurrency,
        onProcessingStart: onProcessingStart,
      );
    case _ReceiptImportOption.text:
      final rawText = await showDialog<String>(
        context: context,
        builder: (_) => _ReceiptPasteDialog(externalController: pasteController),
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

Future<ReceiptImportOutcome?> _pickAndInterpretImage({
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
  if (file == null) return null;

  onProcessingStart?.call();
  try {
    final draft = await controller.createDraftFromLocalInput(
      sourceChannel: 'camera',
      imagePath: file.path,
      fallbackCurrency: fallbackCurrency,
    );
    return ReceiptImportOutcome(draft: draft, imagePath: file.path);
  } catch (_) {
    return const ReceiptImportOutcome(
      errorMessage: 'Couldn’t read this receipt. Enter the details below.',
    );
  }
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
      widget.externalController ?? (_ownedController ??= TextEditingController());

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
