import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'pending_drafts_section.dart';
import 'log_transaction_screen.dart';
import 'spend_style.dart';

class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key, required this.controller});

  final SpendPauseController controller;

  Future<void> _showTransferDialog(BuildContext context) async {
    if (controller.accounts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add two accounts to log a transfer.')),
      );
      return;
    }

    var fromId = controller.accounts.first.id;
    var toId = controller.accounts[1].id;
    String currencyOf(String id) => controller.accounts
        .firstWhere((account) => account.id == id)
        .currency
        .toUpperCase();
    final amountCtrl = TextEditingController();
    final feeCtrl = TextEditingController(text: '0');

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Log a transfer'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: fromId,
                decoration: const InputDecoration(labelText: 'From'),
                items: controller.accounts
                    .map(
                      (a) => DropdownMenuItem(value: a.id, child: Text(a.name)),
                    )
                    .toList(),
                onChanged: (v) => setModalState(() => fromId = v ?? fromId),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: toId,
                decoration: const InputDecoration(labelText: 'To'),
                items: controller.accounts
                    .map(
                      (a) => DropdownMenuItem(value: a.id, child: Text(a.name)),
                    )
                    .toList(),
                onChanged: (v) => setModalState(() => toId = v ?? toId),
              ),
              const SizedBox(height: 8),
              if (currencyOf(fromId) != currencyOf(toId))
                const Text('Choose accounts with the same currency.'),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Amount (${currencyOf(fromId)})',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: feeCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Fee (${currencyOf(fromId)}, optional)',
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
              onPressed:
                  fromId == toId || currencyOf(fromId) != currencyOf(toId)
                  ? null
                  : () async {
                      final parsedAmt = Money.parse(
                        amountCtrl.text,
                        fallbackCurrency: currencyOf(fromId),
                      );
                      final parsedFee = Money.parse(
                        feeCtrl.text,
                        fallbackCurrency: currencyOf(fromId),
                      );
                      if (parsedAmt == null ||
                          parsedAmt.amountMinor <= 0 ||
                          parsedAmt.currency != currencyOf(fromId) ||
                          (parsedFee != null &&
                              parsedFee.currency != currencyOf(fromId))) {
                        return;
                      }
                      await controller.recordTransfer(
                        fromAccountId: fromId,
                        toAccountId: toId,
                        amountMinor: parsedAmt.amountMinor,
                        currency: parsedAmt.currency,
                        feeMinor: parsedFee?.amountMinor ?? 0,
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
              child: const Text('Save transfer'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReconcileDialog(BuildContext context) async {
    if (controller.accounts.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Add an account first.')));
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
            title: const Text('Adjust a balance'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedAcc.id,
                  decoration: const InputDecoration(labelText: 'Account'),
                  items: controller.accounts
                      .map(
                        (a) =>
                            DropdownMenuItem(value: a.id, child: Text(a.name)),
                      )
                      .toList(),
                  onChanged: (v) {
                    final found = controller.accounts.firstWhere(
                      (a) => a.id == v,
                    );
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
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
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
    final accountCurrency =
        tx.accountCurrency ??
        controller.accounts
            .where(
              (account) =>
                  account.id == tx.accountId &&
                  account.currency.toUpperCase() != tx.currency,
            )
            .firstOrNull
            ?.currency
            .toUpperCase();
    final accountAmountCtrl = TextEditingController(
      text: tx.accountAmountMinor == null
          ? ''
          : (tx.accountAmountMinor! / 100).toStringAsFixed(2),
    );
    var estimated = tx.accountAmountEstimated;
    String? error;
    var category = tx.category;
    var type = tx.type;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Edit transaction'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: merchantCtrl,
                decoration: const InputDecoration(labelText: 'Name or note'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                readOnly: accountCurrency != null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Amount (${tx.currency})',
                ),
              ),
              const SizedBox(height: 8),
              if (accountCurrency != null)
                TextField(
                  controller: accountAmountCtrl,
                  decoration: InputDecoration(
                    labelText: estimated
                        ? 'Estimated account amount ($accountCurrency)'
                        : 'Account amount ($accountCurrency)',
                    errorText: error,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setModalState(() {
                    estimated = false;
                    error = null;
                  }),
                ),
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
                final accountAmount = accountCurrency == null
                    ? null
                    : Money.parse(
                        accountAmountCtrl.text,
                        fallbackCurrency: accountCurrency,
                      );
                if (accountCurrency != null &&
                    (accountAmount == null ||
                        accountAmount.amountMinor <= 0 ||
                        accountAmount.currency != accountCurrency)) {
                  setModalState(
                    () => error = 'Enter an amount in $accountCurrency.',
                  );
                  return;
                }
                await controller.saveTransaction(
                  tx.copyWith(
                    merchant: merchantCtrl.text.trim(),
                    amountMinor: parsed.amountMinor,
                    accountAmountMinor: accountAmount?.amountMinor,
                    accountCurrency: accountCurrency,
                    accountAmountEstimated: estimated,
                    type: type,
                    category: category.trim().isEmpty
                        ? tx.category
                        : category.trim(),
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
    accountAmountCtrl.dispose();
    amountCtrl.dispose();
    merchantCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final txs = controller.transactions;
    final scheme = Theme.of(context).colorScheme;
    final dates = MaterialLocalizations.of(context);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: spendPagePadding.copyWith(bottom: txs.isEmpty ? 32 : 0),
          sliver: SliverList.list(
            children: [
              const SpendPageTitle('Activity'),
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) =>
                              LogTransactionScreen(controller: controller),
                        ),
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Log transaction'),
                    ),
                  ),
                  PopupMenuButton<_ActivityAction>(
                    tooltip: 'More activity actions',
                    icon: const Icon(Icons.more_horiz_rounded),
                    onSelected: (action) => switch (action) {
                      _ActivityAction.transfer => _showTransferDialog(context),
                      _ActivityAction.adjust => _showReconcileDialog(context),
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: _ActivityAction.transfer,
                        child: Text('Log a transfer'),
                      ),
                      PopupMenuItem(
                        value: _ActivityAction.adjust,
                        child: Text('Adjust a balance'),
                      ),
                    ],
                  ),
                ],
              ),
              if (controller.pendingDrafts.isNotEmpty) ...[
                const SizedBox(height: 16),
                PendingDraftsSection(controller: controller),
              ],
              const SizedBox(height: 22),
              if (txs.isEmpty)
                const SpendNote('No transactions yet')
              else
                const SpendSectionLabel('Transactions'),
            ],
          ),
        ),
        if (txs.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
            sliver: SliverList.builder(
              itemCount: txs.length,
              itemBuilder: (context, index) {
                final tx = txs[index];
                return Material(
                  color: scheme.surface,
                  borderRadius: BorderRadius.vertical(
                    top: index == 0 ? const Radius.circular(18) : Radius.zero,
                    bottom: index == txs.length - 1
                        ? const Radius.circular(18)
                        : Radius.zero,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      if (index != 0) const Divider(indent: 16, endIndent: 16),
                      _TransactionRow(
                        transaction: tx,
                        date: dates.formatShortMonthDay(
                          tx.occurredAt.toLocal(),
                        ),
                        creditColor: scheme.primary,
                        onTap: () => _showEditTransactionDialog(context, tx),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

enum _ActivityAction { transfer, adjust }

class _TransactionRow extends StatelessWidget {
  const _TransactionRow({
    required this.transaction,
    required this.date,
    required this.creditColor,
    required this.onTap,
  });

  final TransactionRecord transaction;
  final String date;
  final Color creditColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tx = transaction;
    final inflow =
        tx.type == TransactionType.income ||
        tx.type == TransactionType.refund ||
        (tx.type == TransactionType.adjustment && tx.amountMinor > 0);
    final sign = tx.type == TransactionType.transfer
        ? ''
        : (inflow ? '+' : '−');
    final attachedCount = tx.attachedReceiptHashes.length;
    return ListTile(
      minTileHeight: 68,
      title: Text(tx.merchant),
      subtitle: Text(
        '${tx.category} · $date'
        '${tx.accountAmountMinor == null ? '' : '\n${tx.accountAmountEstimated ? 'Estimated account amount' : 'Account amount'} ${Money.format(tx.accountAmountMinor!, currency: tx.accountCurrency ?? tx.currency)}'}'
        '${attachedCount > 0 ? ' · $attachedCount ${attachedCount == 1 ? 'receipt' : 'receipts'}' : ''}',
      ),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 116),
        child: Text(
          '$sign${Money.format(tx.amountMinor.abs(), currency: tx.currency)}',
          textAlign: TextAlign.end,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: inflow ? creditColor : null,
          ),
        ),
      ),
      onTap: onTap,
    );
  }
}
