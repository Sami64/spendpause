import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../domain/money.dart';

const _limitCategories = [
  'Shopping',
  'Groceries',
  'Dining',
  'Transport',
  'Entertainment',
  'Health',
];

/// Prompts the user to create an upcoming bill obligation without saving it yet.
Future<BillObligation?> showAddBillDialog(
  BuildContext context, {
  required String currency,
}) => showDialog<BillObligation>(
  context: context,
  builder: (_) => _AddBillDialog(currency: currency),
);

/// Prompts the user to configure a weekly or monthly category limit without saving it yet.
Future<CategoryLimit?> showAddLimitDialog(
  BuildContext context, {
  required String currency,
}) => showDialog<CategoryLimit>(
  context: context,
  builder: (_) => _AddLimitDialog(currency: currency),
);

class _AddBillDialog extends StatefulWidget {
  const _AddBillDialog({required this.currency});

  final String currency;

  @override
  State<_AddBillDialog> createState() => _AddBillDialogState();
}

class _AddBillDialogState extends State<_AddBillDialog> {
  final _titleCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  DateTime _dueDate = DateTime.now().add(const Duration(days: 7));

  @override
  void dispose() {
    _titleCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    final parsed = Money.parse(
      _amountCtrl.text,
      fallbackCurrency: widget.currency,
    );
    if (title.isEmpty || parsed == null || parsed.amountMinor <= 0) return;

    Navigator.pop(
      context,
      BillObligation(
        id: 'bill_${DateTime.now().microsecondsSinceEpoch}',
        title: title,
        amountMinor: parsed.amountMinor,
        currency: parsed.currency,
        dueDate: _dueDate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add bill'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const Key('bill_title_field'),
          controller: _titleCtrl,
          decoration: const InputDecoration(labelText: 'Bill name'),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('bill_amount_field'),
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Amount (${widget.currency})'),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Due ${MaterialLocalizations.of(context).formatShortMonthDay(_dueDate.toLocal())}',
            ),
            TextButton(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _dueDate,
                  firstDate: DateTime.now().subtract(const Duration(days: 30)),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (picked != null && mounted) {
                  setState(() => _dueDate = picked);
                }
              },
              child: const Text('Change date'),
            ),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save_bill_btn'),
        onPressed: _submit,
        child: const Text('Save bill'),
      ),
    ],
  );
}

/// Prompts the user to configure an optional monthly payday (`1–31`).
/// Returns `null` if cancelled, or `cleared: true` when explicitly cleared.
Future<({bool cleared, int? day})?> showPaydayDialog(
  BuildContext context, {
  int? initialDay,
}) => showDialog<({bool cleared, int? day})>(
  context: context,
  builder: (_) => _PaydayDialog(initialDay: initialDay),
);

class _PaydayDialog extends StatefulWidget {
  const _PaydayDialog({this.initialDay});

  final int? initialDay;

  @override
  State<_PaydayDialog> createState() => _PaydayDialogState();
}

class _PaydayDialogState extends State<_PaydayDialog> {
  late String _input = widget.initialDay?.toString() ?? '';

  @override
  Widget build(BuildContext context) {
    final day = int.tryParse(_input.trim());
    final valid = day != null && day >= 1 && day <= 31;
    return AlertDialog(
      scrollable: true,
      title: const Text('Payday'),
      content: TextFormField(
        key: const Key('payday_day_field'),
        initialValue: _input,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: 'Day of the month (1–31)',
        ),
        onChanged: (value) => setState(() => _input = value),
      ),
      actions: [
        if (widget.initialDay != null)
          TextButton(
            onPressed: () => Navigator.pop(context, (cleared: true, day: null)),
            child: const Text('Clear payday'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('save_payday_btn'),
          onPressed: valid
              ? () => Navigator.pop(context, (cleared: false, day: day))
              : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _AddLimitDialog extends StatefulWidget {
  const _AddLimitDialog({required this.currency});

  final String currency;

  @override
  State<_AddLimitDialog> createState() => _AddLimitDialogState();
}

class _AddLimitDialogState extends State<_AddLimitDialog> {
  String _category = 'Shopping';
  BudgetPeriod _period = BudgetPeriod.monthly;
  final _amountCtrl = TextEditingController();

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = Money.parse(
      _amountCtrl.text,
      fallbackCurrency: widget.currency,
    );
    if (parsed == null || parsed.amountMinor <= 0) return;

    Navigator.pop(
      context,
      CategoryLimit(
        id: 'lim_${_category.toLowerCase()}_${_period.name}',
        category: _category,
        period: _period,
        limitMinor: parsed.amountMinor,
        currency: parsed.currency,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add limit'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _category,
          decoration: const InputDecoration(labelText: 'Category'),
          items: [
            for (final category in _limitCategories)
              DropdownMenuItem(value: category, child: Text(category)),
          ],
          onChanged: (v) => setState(() => _category = v ?? _category),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<BudgetPeriod>(
          initialValue: _period,
          decoration: const InputDecoration(labelText: 'Repeats'),
          items: const [
            DropdownMenuItem(
              value: BudgetPeriod.monthly,
              child: Text('Monthly'),
            ),
            DropdownMenuItem(value: BudgetPeriod.weekly, child: Text('Weekly')),
          ],
          onChanged: (v) => setState(() => _period = v ?? _period),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('limit_amount_field'),
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Limit (${widget.currency})'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save_limit_btn'),
        onPressed: _submit,
        child: const Text('Save limit'),
      ),
    ],
  );
}
