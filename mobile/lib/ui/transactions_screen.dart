import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'pending_drafts_section.dart';

class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key, required this.controller});

  final SpendPauseController controller;

  Future<void> _showTransferDialog(BuildContext context) async {
    if (controller.accounts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least two accounts to record a transfer.'),
        ),
      );
      return;
    }

    var fromId = controller.accounts.first.id;
    var toId = controller.accounts[1].id;
    final amountCtrl = TextEditingController();
    final feeCtrl = TextEditingController(text: '0');

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Transfer between accounts'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: fromId,
                decoration: const InputDecoration(labelText: 'From account'),
                items: controller.accounts
                    .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                    .toList(),
                onChanged: (v) => setModalState(() => fromId = v ?? fromId),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: toId,
                decoration: const InputDecoration(labelText: 'To account'),
                items: controller.accounts
                    .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                    .toList(),
                onChanged: (v) => setModalState(() => toId = v ?? toId),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Transfer amount (${controller.primaryCurrency})',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: feeCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Separate fee (${controller.primaryCurrency}, optional)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (fromId == toId) return;
                final parsedAmt = Money.parse(
                  amountCtrl.text,
                  fallbackCurrency: controller.primaryCurrency,
                );
                final parsedFee = Money.parse(
                  feeCtrl.text,
                  fallbackCurrency: controller.primaryCurrency,
                );
                if (parsedAmt == null || parsedAmt.amountMinor <= 0) return;
                await controller.recordTransfer(
                  fromAccountId: fromId,
                  toAccountId: toId,
                  amountMinor: parsedAmt.amountMinor,
                  currency: parsedAmt.currency,
                  feeMinor: parsedFee?.amountMinor ?? 0,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Record transfer'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReconcileDialog(BuildContext context) async {
    if (controller.accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add an account first to reconcile its balance.')),
      );
      return;
    }

    var selectedAcc = controller.accounts.first;
    final actualCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final current = controller.accountBalances[selectedAcc.id] ?? 0;
          return AlertDialog(
            title: const Text('Reconcile account balance'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedAcc.id,
                  decoration: const InputDecoration(labelText: 'Account'),
                  items: controller.accounts
                      .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                      .toList(),
                  onChanged: (v) {
                    final found = controller.accounts.firstWhere((a) => a.id == v);
                    setModalState(() => selectedAcc = found);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Current tracked: ${Money.format(current, currency: selectedAcc.currency)}',
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: actualCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Actual balance (${selectedAcc.currency})',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  final parsed = Money.parse(
                    actualCtrl.text,
                    fallbackCurrency: selectedAcc.currency,
                  );
                  if (parsed == null) return;
                  await controller.reconcileAccountBalance(
                    account: selectedAcc,
                    actualBalanceMinor: parsed.amountMinor,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Save adjustment'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showEditTransactionDialog(
    BuildContext context,
    TransactionRecord tx,
  ) async {
    final merchantCtrl = TextEditingController(text: tx.merchant);
    final amountCtrl = TextEditingController(
      text: (tx.amountMinor.abs() / 100).toStringAsFixed(2),
    );
    var category = tx.category;
    var type = tx.type;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Edit confirmed entry'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: merchantCtrl,
                decoration: const InputDecoration(labelText: 'Merchant / Title'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'Amount (${tx.currency})'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<TransactionType>(
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Type'),
                items: TransactionType.values
                    .map((t) => DropdownMenuItem(value: t, child: Text(t.name)))
                    .toList(),
                onChanged: (v) => setModalState(() => type = v ?? type),
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (v) => category = v,
                controller: TextEditingController(text: category),
                decoration: const InputDecoration(labelText: 'Category'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await controller.deleteTransaction(tx.id);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Delete'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final parsed = Money.parse(
                  amountCtrl.text,
                  fallbackCurrency: tx.currency,
                );
                if (parsed == null) return;
                await controller.saveTransaction(
                  tx.copyWith(
                    merchant: merchantCtrl.text.trim(),
                    amountMinor: parsed.amountMinor,
                    type: type,
                    category: category.trim().isEmpty ? tx.category : category.trim(),
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final txs = controller.transactions;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _showTransferDialog(context),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Transfer'),
            ),
            OutlinedButton.icon(
              onPressed: () => _showReconcileDialog(context),
              icon: const Icon(Icons.tune),
              label: const Text('Reconcile balance'),
            ),
          ],
        ),
        if (controller.pendingDrafts.isNotEmpty) ...[
          const SizedBox(height: 16),
          PendingDraftsSection(controller: controller),
        ],
        const SizedBox(height: 16),
        if (txs.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'No confirmed transactions yet. Tap "Log a transaction" on Home to record spending, income, or refunds.',
              ),
            ),
          )
        else
          ...txs.map((tx) {
            final isInflow = tx.type == TransactionType.income ||
                tx.type == TransactionType.refund ||
                (tx.type == TransactionType.adjustment && tx.amountMinor > 0);
            final prefix = tx.type == TransactionType.transfer
                ? ''
                : (isInflow ? '+' : '-');
            final attachedCount = tx.attachedReceiptHashes.length;
            return Card(
              child: ListTile(
                title: Text(tx.merchant),
                subtitle: Text(
                  '${tx.category} · ${tx.type.name}'
                  '${attachedCount > 1 ? ' · $attachedCount receipts attached' : ''}'
                  ' · ${tx.inferenceSource.receiptBadgeLabel}',
                ),
                trailing: Text(
                  '$prefix${Money.format(tx.amountMinor.abs(), currency: tx.currency)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: isInflow ? Colors.teal.shade700 : null,
                  ),
                ),
                onTap: () => _showEditTransactionDialog(context, tx),
              ),
            );
          }),
      ],
    );
  }
}
