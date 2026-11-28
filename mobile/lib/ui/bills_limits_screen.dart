import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';

class BillsLimitsScreen extends StatelessWidget {
  const BillsLimitsScreen({super.key, required this.controller});

  final SpendPauseController controller;

  Future<void> _showAddBillDialog(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    var dueDate = DateTime.now().add(const Duration(days: 7));

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Add upcoming bill'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Bill name (e.g. ECG Prepaid)'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Amount (${controller.primaryCurrency})',
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Due: ${dueDate.toLocal().toString().split(' ').first}'),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: dueDate,
                        firstDate: DateTime.now().subtract(const Duration(days: 30)),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null) setModalState(() => dueDate = picked);
                    },
                    child: const Text('Pick date'),
                  ),
                ],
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
                  amountCtrl.text,
                  fallbackCurrency: controller.primaryCurrency,
                );
                if (parsed == null || titleCtrl.text.trim().isEmpty) return;
                await controller.saveBill(
                  BillObligation(
                    id: 'bill_${DateTime.now().microsecondsSinceEpoch}',
                    title: titleCtrl.text.trim(),
                    amountMinor: parsed.amountMinor,
                    currency: parsed.currency,
                    dueDate: dueDate,
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save bill'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPayBillDialog(
    BuildContext context,
    BillObligation bill,
  ) async {
    if (controller.accounts.isEmpty) {
      await controller.markBillPaid(bill: bill, accountId: '');
      return;
    }

    var accountId = controller.accounts.first.id;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: Text('Mark "${bill.title}" paid'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Records a confirmed ${Money.format(bill.amountMinor, currency: bill.currency)} debit and closes this obligation in one operation.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: accountId,
                decoration: const InputDecoration(labelText: 'Pay from account'),
                items: controller.accounts
                    .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                    .toList(),
                onChanged: (v) => setModalState(() => accountId = v ?? accountId),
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
                await controller.markBillPaid(bill: bill, accountId: accountId);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Confirm paid'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddLimitDialog(BuildContext context) async {
    var category = 'Shopping';
    var period = BudgetPeriod.monthly;
    final amountCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Add category limit'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: const [
                  DropdownMenuItem(value: 'Shopping', child: Text('Shopping')),
                  DropdownMenuItem(value: 'Groceries', child: Text('Groceries')),
                  DropdownMenuItem(value: 'Dining', child: Text('Dining')),
                  DropdownMenuItem(value: 'Transport', child: Text('Transport')),
                  DropdownMenuItem(value: 'Entertainment', child: Text('Entertainment')),
                  DropdownMenuItem(value: 'Health', child: Text('Health')),
                ],
                onChanged: (v) => setModalState(() => category = v ?? category),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<BudgetPeriod>(
                initialValue: period,
                decoration: const InputDecoration(labelText: 'Period'),
                items: const [
                  DropdownMenuItem(value: BudgetPeriod.monthly, child: Text('Monthly')),
                  DropdownMenuItem(value: BudgetPeriod.weekly, child: Text('Weekly')),
                ],
                onChanged: (v) => setModalState(() => period = v ?? period),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Limit (${controller.primaryCurrency})',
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
                  amountCtrl.text,
                  fallbackCurrency: controller.primaryCurrency,
                );
                if (parsed == null || parsed.amountMinor <= 0) return;
                await controller.saveCategoryLimit(
                  CategoryLimit(
                    id: 'lim_${category.toLowerCase()}_${period.name}',
                    category: category,
                    period: period,
                    limitMinor: parsed.amountMinor,
                    currency: parsed.currency,
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save limit'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currency = controller.primaryCurrency;
    final tracked = controller.primaryTrackedBalanceMinor;
    final upcomingTotal = controller.primaryUpcomingBillsMinor;
    final projectedAfterBills = controller.projectedAfterBillsMinor;
    final upcomingBills = controller.obligations
        .where((b) => b.status == ObligationStatus.upcoming)
        .toList();
    final paidBills = controller.obligations
        .where((b) => b.status == ObligationStatus.paid)
        .toList();
    final limitStatuses = controller.currentCategoryLimitStatuses();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Upcoming Bills',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => _showAddBillDialog(context),
                      icon: const Icon(Icons.add),
                      label: const Text('Add bill'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (tracked != null) ...[
                  Text('Tracked balance: ${Money.format(tracked, currency: currency)}'),
                  Text(
                    'Upcoming bills due: ${Money.format(upcomingTotal, currency: currency)}',
                  ),
                  Text(
                    'Projected remaining after bills: ${Money.format(projectedAfterBills ?? tracked, currency: currency)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: (projectedAfterBills ?? 0) < 0
                          ? Colors.red.shade700
                          : Colors.teal.shade800,
                    ),
                  ),
                  if (projectedAfterBills != null && projectedAfterBills < 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Shortfall warning: upcoming bills exceed tracked balance by ${Money.format(projectedAfterBills.abs(), currency: currency)}.',
                        style: TextStyle(
                          color: Colors.red.shade700,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                if (upcomingBills.isEmpty)
                  const Text('No upcoming bills right now.')
                else
                  ...upcomingBills.map(
                    (bill) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(bill.title),
                      subtitle: Text(
                        'Due ${bill.dueDate.toLocal().toString().split(' ').first} · ${Money.format(bill.amountMinor, currency: bill.currency)}',
                      ),
                      trailing: FilledButton(
                        onPressed: () => _showPayBillDialog(context, bill),
                        child: const Text('Mark paid'),
                      ),
                    ),
                  ),
                if (paidBills.isNotEmpty) ...[
                  const Divider(),
                  const Text(
                    'Recently paid bills',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  ...paidBills.map(
                    (bill) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.check_circle, color: Colors.teal),
                      title: Text(bill.title),
                      trailing: Text(
                        Money.format(bill.amountMinor, currency: bill.currency),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Category Limits',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => _showAddLimitDialog(context),
                      icon: const Icon(Icons.add),
                      label: const Text('Add limit'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (limitStatuses.isEmpty)
                  const Text(
                    'No category limits set yet. Add a weekly or monthly limit anytime.',
                  )
                else
                  ...limitStatuses.map((s) {
                    final ratio = (s.spentMinor / s.limit.limitMinor).clamp(0.0, 1.0);
                    final rem = s.remainingMinor;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '${s.limit.category} (${s.limit.period.name})',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                rem >= 0
                                    ? '${Money.format(rem, currency: s.limit.currency)} remaining'
                                    : '${Money.format(rem.abs(), currency: s.limit.currency)} over limit',
                                style: TextStyle(
                                  color: rem < 0
                                      ? Colors.red.shade700
                                      : Colors.teal.shade800,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: ratio,
                            color: rem < 0 ? Colors.red : Colors.teal,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${Money.format(s.spentMinor, currency: s.limit.currency)} of ${Money.format(s.limit.limitMinor, currency: s.limit.currency)} (${s.periodKey})',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    );
                  }),
                const Divider(),
                SwitchListTile(
                  key: const Key('notifications_opt_in_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Opt-in threshold & bill reminders'),
                  subtitle: const Text(
                    'Receive local alerts at 80%/100% category limits, upcoming bills, and 24-hour pauses.',
                  ),
                  value: controller.notificationsOptIn,
                  onChanged: (v) async {
                    final enabled = await controller.setNotificationsOptIn(v);
                    if (v && !enabled && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Notification permission was declined. Enable notifications in device settings to receive reminders.',
                          ),
                        ),
                      );
                    }
                  },
                ),
                if (controller.notificationsOptIn) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      key: const Key('send_test_notification_btn'),
                      onPressed: () async {
                        await controller.sendTestNotification();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Test reminder notification sent.'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.notifications_active_outlined, size: 18),
                      label: const Text('Send test reminder'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
