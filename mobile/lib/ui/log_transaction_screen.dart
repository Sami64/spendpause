import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';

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
    } else if (widget.initialSharedText != null || widget.initialImagePath != null) {
      _pasteCtrl.text = widget.initialSharedText ?? '';
      WidgetsBinding.instance.addPostFrameCallback((_) {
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
    _amountCtrl.text =
        draft.amountMinor > 0 ? (draft.amountMinor / 100).toStringAsFixed(2) : '';
    _currency = draft.currency;
    _category = _categories.contains(draft.suggestedCategory)
        ? draft.suggestedCategory
        : 'Other';
    if (draft.accountId != null &&
        widget.controller.accounts.any((a) => a.id == draft.accountId)) {
      _selectedAccountId = draft.accountId;
    }
    _statusMessage = draft.errorMessage ??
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

  Future<void> _pickReceiptImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: source, imageQuality: 85);
      if (file == null) return;
      await _interpretDraft(sourceChannel: 'camera', imagePath: file.path);
    } catch (e) {
      setState(() {
        _statusMessage =
            'Camera/gallery permission unavailable ($e). Enter the amount manually below.';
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
        _statusMessage = 'Paste receipt/alert text or import a screenshot first.';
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
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Could not process this receipt ($e). You can enter the transaction manually below.';
        _statusIsError = true;
        _processing = false;
      });
    }
  }

  Future<void> _confirmPayment() async {
    final parsed = Money.parse(_amountCtrl.text, fallbackCurrency: _currency);
    if (parsed == null || parsed.amountMinor <= 0) {
      setState(() {
        _statusMessage = 'Enter a valid amount before confirming.';
        _statusIsError = true;
      });
      return;
    }
    final merchant = _merchantCtrl.text.trim().isEmpty
        ? 'Manual transaction'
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Receipt attached to existing payment without debiting again.'),
        ),
      );
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.controller.accounts;
    final badgeLabel = _activeDraft != null
        ? _activeDraft!.inferenceSource.receiptBadgeLabel
        : 'Entered manually';

    return Scaffold(
      appBar: AppBar(title: const Text('Log a transaction')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Private receipts & SMS/MoMo alerts are interpreted locally only. Balances update only after you confirm.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _processing
                    ? null
                    : () => _pickReceiptImage(ImageSource.camera),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Scan receipt'),
              ),
              OutlinedButton.icon(
                onPressed: _processing
                    ? null
                    : () => _pickReceiptImage(ImageSource.gallery),
                icon: const Icon(Icons.photo_library),
                label: const Text('Import screenshot'),
              ),
              OutlinedButton.icon(
                onPressed: _processing
                    ? null
                    : () {
                        const sample =
                            'Debit Alert: GHS 80.00 spent at Makola Fresh Mart on 2026-11-21 via Bank Card. Ref: TXN-882104.';
                        _pasteCtrl.text = sample;
                        _interpretDraft(sourceChannel: 'sms', rawText: sample);
                      },
                icon: const Icon(Icons.receipt_long),
                label: const Text('Load GH₵80 fixture'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pasteCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Paste SMS, MoMo, or email receipt text',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: _processing
                  ? null
                  : () => _interpretDraft(
                        sourceChannel: 'sms',
                        rawText: _pasteCtrl.text,
                      ),
              child: Text(_processing ? 'Processing locally…' : 'Create draft'),
            ),
          ),
          if (_processing) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ],
          if (_statusMessage != null) ...[
            const SizedBox(height: 10),
            Card(
              key: const Key('draft_status_banner'),
              color: _statusIsError ? Colors.red.shade50 : Colors.teal.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _statusIsError ? Icons.error_outline : Icons.info_outline,
                      color: _statusIsError ? Colors.red.shade700 : Colors.teal.shade800,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: TextStyle(
                          color: _statusIsError ? Colors.red.shade800 : Colors.teal.shade900,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_duplicateMatch != null) ...[
            const SizedBox(height: 12),
            Card(
              color: Colors.amber.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Possible duplicate payment found',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Matches confirmed ${_duplicateMatch!.merchant} for '
                      '${Money.format(_duplicateMatch!.amountMinor, currency: _duplicateMatch!.currency)}.',
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonal(
                      key: const Key('attach_duplicate_btn'),
                      onPressed: _attachToExisting,
                      child: const Text('Attach receipt without debiting again'),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const Divider(height: 28),
          Text(
            'Review & confirm draft',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<TransactionType>(
            segments: const [
              ButtonSegment(value: TransactionType.expense, label: Text('Expense')),
              ButtonSegment(value: TransactionType.income, label: Text('Income')),
              ButtonSegment(value: TransactionType.refund, label: Text('Refund')),
            ],
            selected: {_entryType},
            onSelectionChanged: (s) => setState(() => _entryType = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('draft_merchant_field'),
            controller: _merchantCtrl,
            decoration: const InputDecoration(
              labelText: 'Merchant / Description',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('draft_amount_field'),
            controller: _amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Amount ($_currency)',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(
              labelText: 'Category',
              border: OutlineInputBorder(),
            ),
            items: _categories
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (v) => setState(() => _category = v ?? 'Other'),
          ),
          if (accounts.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _selectedAccountId,
              decoration: const InputDecoration(
                labelText: 'Payment account',
                border: OutlineInputBorder(),
              ),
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
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('confirm_transaction_btn'),
            onPressed: _confirmPayment,
            child: const Text('Confirm payment'),
          ),
          if (widget.initialDraft != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('discard_active_draft_btn'),
              onPressed: () async {
                await widget.controller.discardReceiptDraft(widget.initialDraft!.id);
                if (context.mounted) Navigator.pop(context, false);
              },
              child: const Text('Discard pending draft'),
            ),
          ],
          const SizedBox(height: 14),
          // Visible provenance badge at the bottom of the mobile draft
          Center(
            child: Chip(
              key: const Key('draft_source_badge'),
              avatar: Icon(
                _activeDraft?.inferenceSource == InferenceSource.onDevice
                    ? Icons.verified_user_outlined
                    : Icons.edit_outlined,
                size: 16,
              ),
              label: Text(badgeLabel),
            ),
          ),
        ],
      ),
    );
  }
}
