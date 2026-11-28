import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'spend_style.dart';

class LogTransactionScreen extends StatefulWidget {
  const LogTransactionScreen({
    super.key,
    required this.controller,
    this.initialSharedText,
    this.initialImagePath,
    this.initialDraft,
  });

  final SpendPauseController controller;
  final String? initialSharedText;
  final String? initialImagePath;
  final ReceiptDraft? initialDraft;

  @override
  State<LogTransactionScreen> createState() => _LogTransactionScreenState();
}

class _LogTransactionScreenState extends State<LogTransactionScreen> {
  final _pasteCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();

  ReceiptDraft? _activeDraft;
  TransactionRecord? _duplicateMatch;
  TransactionType _entryType = TransactionType.expense;
  String _category = 'Groceries';
  String _currency = 'GHS';
  String? _selectedAccountId;
  bool _processing = false;
  String? _statusMessage;
  bool _statusIsError = false;

  static const _categories = [
    'Groceries',
    'Shopping',
    'Transport',
    'Dining',
    'Bills & Utilities',
    'Health',
    'Entertainment',
    'Income',
    'Refund',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _currency = widget.controller.primaryCurrency;
    if (widget.controller.accounts.isNotEmpty) {
      _selectedAccountId = widget.controller.accounts.first.id;
    }
    if (widget.initialDraft != null) {
      _applyDraftToForm(widget.initialDraft!);
    } else if (widget.initialSharedText != null ||
        widget.initialImagePath != null) {
      _pasteCtrl.text = widget.initialSharedText ?? '';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _interpretDraft(
          sourceChannel: 'share',
          rawText: widget.initialSharedText,
          imagePath: widget.initialImagePath,
        );
      });
    }
  }

  void _applyDraftToForm(ReceiptDraft draft, {String? imagePath}) {
    final dup = draft.errorMessage == null
        ? widget.controller.findDuplicateForDraft(draft)
        : null;

    if (draft.errorMessage != null && draft.amountMinor <= 0) {
      _activeDraft = draft.rawSnippet != null ? draft : null;
      _duplicateMatch = null;
      if (draft.rawSnippet != null && draft.rawSnippet!.isNotEmpty) {
        _pasteCtrl.text = draft.rawSnippet!;
      } else if (imagePath != null) {
        _pasteCtrl.clear();
      }
      _merchantCtrl.text = draft.merchant;
      _amountCtrl.clear();
      _statusMessage = draft.errorMessage;
      _statusIsError = true;
      return;
    }

    _activeDraft = draft;
    _duplicateMatch = dup;
    if (draft.rawSnippet != null && draft.rawSnippet!.isNotEmpty) {
      _pasteCtrl.text = draft.rawSnippet!;
    }
    _merchantCtrl.text = draft.merchant;
    _amountCtrl.text = draft.amountMinor > 0
        ? (draft.amountMinor / 100).toStringAsFixed(2)
        : '';
    _currency = draft.currency;
    _category = _categories.contains(draft.suggestedCategory)
        ? draft.suggestedCategory
        : 'Other';
    if (draft.accountId != null &&
        widget.controller.accounts.any((a) => a.id == draft.accountId)) {
      _selectedAccountId = draft.accountId;
    }
    _statusMessage =
        draft.errorMessage ??
        (draft.itemSummary.isNotEmpty ? draft.itemSummary : null);
    _statusIsError = draft.errorMessage != null;
  }

  @override
  void dispose() {
    _pasteCtrl.dispose();
    _merchantCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _showReceiptOptions() async {
    final option = await showSpendOptions<_ReceiptOption>(
      context,
      title: 'Use a receipt',
      options: const [
        (
          value: _ReceiptOption.camera,
          label: 'Scan receipt',
          icon: Icons.camera_alt_outlined,
        ),
        (
          value: _ReceiptOption.gallery,
          label: 'Pick a screenshot',
          icon: Icons.photo_library_outlined,
        ),
        (
          value: _ReceiptOption.text,
          label: 'Paste receipt text',
          icon: Icons.content_paste_outlined,
        ),
      ],
    );
    if (!mounted || option == null) return;

    switch (option) {
      case _ReceiptOption.camera:
        await _pickReceiptImage(ImageSource.camera);
      case _ReceiptOption.gallery:
        await _pickReceiptImage(ImageSource.gallery);
      case _ReceiptOption.text:
        final read = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Paste receipt text'),
            scrollable: true,
            content: TextField(
              key: const Key('receipt_paste_field'),
              controller: _pasteCtrl,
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
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Read receipt'),
              ),
            ],
          ),
        );
        if (!mounted || read != true || _pasteCtrl.text.trim().isEmpty) return;
        await _interpretDraft(sourceChannel: 'sms', rawText: _pasteCtrl.text);
    }
  }

  Future<void> _pickReceiptImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: source, imageQuality: 85);
      if (file == null) return;
      await _interpretDraft(sourceChannel: 'camera', imagePath: file.path);
    } catch (_) {
      setState(() {
        _statusMessage = 'Couldn’t open the photo. Enter the details below.';
        _statusIsError = true;
      });
    }
  }

  Future<void> _interpretDraft({
    required String sourceChannel,
    String? rawText,
    String? imagePath,
  }) async {
    if ((imagePath == null || imagePath.isEmpty) &&
        (rawText == null || rawText.trim().isEmpty)) {
      setState(() {
        _statusMessage =
            'Paste receipt/alert text or import a screenshot first.';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _processing = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    try {
      final draft = await widget.controller.createDraftFromLocalInput(
        sourceChannel: sourceChannel,
        rawText: rawText,
        imagePath: imagePath,
      );

      if (!mounted) return;
      setState(() {
        _applyDraftToForm(draft, imagePath: imagePath);
        _processing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Couldn’t read this receipt. Enter the details below.';
        _statusIsError = true;
        _processing = false;
      });
    }
  }

  Future<void> _confirmPayment() async {
    final parsed = Money.parse(_amountCtrl.text, fallbackCurrency: _currency);
    if (parsed == null || parsed.amountMinor <= 0) {
      setState(() {
        _statusMessage = 'Enter an amount greater than zero.';
        _statusIsError = true;
      });
      return;
    }
    final merchant = _merchantCtrl.text.trim().isEmpty
        ? 'Untitled transaction'
        : _merchantCtrl.text.trim();

    if (_activeDraft != null) {
      final editedDraft = _activeDraft!.copyWith(
        merchant: merchant,
        amountMinor: parsed.amountMinor,
        currency: parsed.currency,
        suggestedCategory: _category,
        accountId: _selectedAccountId,
      );
      await widget.controller.confirmReceiptDraft(
        draft: editedDraft,
        selectedAccountId: _selectedAccountId,
        type: _entryType,
      );
    } else {
      await widget.controller.saveTransaction(
        TransactionRecord(
          id: 'tx_${DateTime.now().microsecondsSinceEpoch}',
          type: _entryType,
          amountMinor: parsed.amountMinor,
          currency: parsed.currency,
          merchant: merchant,
          category: _category,
          occurredAt: DateTime.now(),
          accountId: _selectedAccountId,
          inferenceSource:
              _activeDraft?.inferenceSource ?? InferenceSource.manual,
          modelName: _activeDraft?.modelName,
        ),
      );
    }

    if (mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _attachToExisting() async {
    if (_activeDraft == null || _duplicateMatch == null) return;
    await widget.controller.attachDuplicateReceipt(
      draft: _activeDraft!,
      existingTx: _duplicateMatch!,
    );
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Receipt added.')));
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.controller.accounts;

    return Scaffold(
      appBar: AppBar(),
      body: SpendForm(
        title: 'New transaction',
        children: [
          OutlinedButton.icon(
            onPressed: _processing ? null : _showReceiptOptions,
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Use a receipt'),
          ),
          if (spendShowFixtures)
            TextButton(
              onPressed: _processing
                  ? null
                  : () {
                      const sample =
                          'Debit Alert: GHS 80.00 spent at Makola Fresh Mart on 2026-11-21 via Bank Card. Ref: TXN-882104.';
                      _pasteCtrl.text = sample;
                      _interpretDraft(sourceChannel: 'sms', rawText: sample);
                    },
              child: const Text('Load GH₵80 fixture'),
            ),
          if (_processing) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ],
          if (_duplicateMatch != null) ...[
            const SizedBox(height: 12),
            Card(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Already logged?',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Matches ${_duplicateMatch!.merchant} · '
                      '${Money.format(_duplicateMatch!.amountMinor, currency: _duplicateMatch!.currency)}.',
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonal(
                      key: const Key('attach_duplicate_btn'),
                      onPressed: _attachToExisting,
                      child: const Text('Add receipt to this entry'),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          SegmentedButton<TransactionType>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: TransactionType.expense,
                label: Text('Expense'),
              ),
              ButtonSegment(
                value: TransactionType.income,
                label: Text('Income'),
              ),
              ButtonSegment(
                value: TransactionType.refund,
                label: Text('Refund'),
              ),
            ],
            selected: {_entryType},
            onSelectionChanged: (s) => setState(() => _entryType = s.first),
          ),
          const SizedBox(height: 12),
          SpendGroup(
            fields: true,
            children: [
              TextField(
                key: const Key('draft_merchant_field'),
                controller: _merchantCtrl,
                decoration: const InputDecoration(labelText: 'Name or note'),
              ),
              TextField(
                key: const Key('draft_amount_field'),
                controller: _amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: 'Amount ($_currency)'),
              ),
              DropdownButtonFormField<String>(
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Category'),
                items: _categories
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setState(() => _category = v ?? 'Other'),
              ),
              if (accounts.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  initialValue: _selectedAccountId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Account'),
                  items: accounts
                      .map(
                        (a) => DropdownMenuItem(
                          value: a.id,
                          child: Text(
                            '${a.name} (${Money.format(widget.controller.accountBalances[a.id] ?? 0, currency: a.currency)})',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _selectedAccountId = v),
                ),
              ],
            ],
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _statusMessage!,
              key: const Key('draft_status_banner'),
              style: TextStyle(
                color: _statusIsError
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('confirm_transaction_btn'),
            onPressed: _processing ? null : _confirmPayment,
            child: const Text('Save transaction'),
          ),
          if (widget.initialDraft case final initialDraft?) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('discard_active_draft_btn'),
              onPressed: () async {
                await widget.controller.discardReceiptDraft(initialDraft.id);
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Discard draft'),
            ),
          ],
          if (_activeDraft case final draft?) ...[
            const SizedBox(height: 12),
            Center(
              child: Chip(
                key: const Key('draft_source_badge'),
                avatar: Icon(
                  draft.inferenceSource == InferenceSource.onDevice
                      ? Icons.verified_user_outlined
                      : Icons.edit_outlined,
                  size: 16,
                ),
                label: Text(draft.inferenceSource.receiptBadgeLabel),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

enum _ReceiptOption { camera, gallery, text }
