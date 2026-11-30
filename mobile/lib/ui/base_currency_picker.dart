import 'package:material_ui/material_ui.dart';

Future<String?> showBaseCurrencyPicker(
  BuildContext context,
  String current,
) async {
  const currencies = {
    'GHS': 'Ghana cedi',
    'USD': 'US dollar',
    'EUR': 'Euro',
    'GBP': 'Pound sterling',
    'NGN': 'Nigerian naira',
    'KES': 'Kenyan shilling',
  };
  var code = current;
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Base currency'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Used for your budget and as the default for new entries.',
            ),
            for (final currency in currencies.entries)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(currency.value),
                subtitle: Text(currency.key),
                selected: currency.key == current,
                trailing: currency.key == current
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(dialogContext, currency.key),
              ),
            const SizedBox(height: 12),
            TextFormField(
              initialValue: current,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Currency code',
                helperText: 'For example, USD or GHS.',
              ),
              onChanged: (value) =>
                  update(() => code = value.trim().toUpperCase()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: RegExp(r'^[A-Z]{3}$').hasMatch(code)
                ? () => Navigator.pop(dialogContext, code)
                : null,
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
