import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'spend_style.dart';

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
          scrollable: true,
          title: const Text('Add bill'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Bill name'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Amount (${controller.primaryCurrency})',
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Due ${MaterialLocalizations.of(ctx).formatShortMonthDay(dueDate.toLocal())}',
                  ),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: dueDate,
                        firstDate: DateTime.now().subtract(
                          const Duration(days: 30),
                        ),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null) setModalState(() => dueDate = picked);
                    },
                    child: const Text('Change date'),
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
          scrollable: true,
          title: Text('Mark ${bill.title} as paid'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${Money.format(bill.amountMinor, currency: bill.currency)} due',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: accountId,
                decoration: const InputDecoration(labelText: 'Paid from'),
                items: controller.accounts
                    .map(
                      (a) => DropdownMenuItem(value: a.id, child: Text(a.name)),
                    )
                    .toList(),
                onChanged: (v) =>
                    setModalState(() => accountId = v ?? accountId),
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
              child: const Text('Mark as paid'),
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
          scrollable: true,
          title: const Text('Add limit'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: const [
                  DropdownMenuItem(value: 'Shopping', child: Text('Shopping')),
                  DropdownMenuItem(
                    value: 'Groceries',
                    child: Text('Groceries'),
                  ),
                  DropdownMenuItem(value: 'Dining', child: Text('Dining')),
                  DropdownMenuItem(
                    value: 'Transport',
                    child: Text('Transport'),
                  ),
                  DropdownMenuItem(
                    value: 'Entertainment',
                    child: Text('Entertainment'),
                  ),
                  DropdownMenuItem(value: 'Health', child: Text('Health')),
                ],
                onChanged: (v) => setModalState(() => category = v ?? category),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<BudgetPeriod>(
                initialValue: period,
                decoration: const InputDecoration(labelText: 'Repeats'),
                items: const [
                  DropdownMenuItem(
                    value: BudgetPeriod.monthly,
                    child: Text('Monthly'),
                  ),
                  DropdownMenuItem(
                    value: BudgetPeriod.weekly,
                    child: Text('Weekly'),
                  ),
                ],
                onChanged: (v) => setModalState(() => period = v ?? period),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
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

  Future<void> _showBudgetSettings(BuildContext context) =>
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 480),
        builder: (context) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final payday = controller.paydayDayOfMonth;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Budget settings',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.calendar_today_outlined),
                      title: const Text('Payday'),
                      subtitle: payday == null
                          ? null
                          : Text('Day $payday of each month'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _editPayday(context),
                    ),
                    const Divider(),
                    SwitchListTile(
                      key: const Key('notifications_opt_in_switch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Reminders'),
                      subtitle: const Text(
                        'Bills, spending limits, and paused purchases.',
                      ),
                      value: controller.notificationsOptIn,
                      onChanged: (value) async {
                        final enabled = await controller.setNotificationsOptIn(
                          value,
                        );
                        if (value && !enabled && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Allow notifications in your phone’s settings to get reminders.',
                              ),
                            ),
                          );
                        }
                      },
                    ),
                    if (controller.notificationsOptIn)
                      TextButton(
                        key: const Key('send_test_notification_btn'),
                        onPressed: () async {
                          await controller.sendTestNotification();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Test reminder sent.'),
                              ),
                            );
                          }
                        },
                        child: const Text('Send test reminder'),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      );

  Future<void> _editPayday(BuildContext context) async {
    final previousDay = controller.paydayDayOfMonth;
    var input = previousDay?.toString() ?? '';
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final day = int.tryParse(input.trim());
          final valid = day != null && day >= 1 && day <= 31;
          Future<void> save(int? day) async {
            await controller.setPaydayDay(day);
            if (context.mounted) Navigator.pop(context);
          }

          return AlertDialog(
            scrollable: true,
            title: const Text('Payday'),
            content: TextFormField(
              initialValue: input,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Day of the month (1–31)',
              ),
              onChanged: (value) => setDialogState(() => input = value),
            ),
            actions: [
              if (previousDay != null)
                TextButton(
                  onPressed: () => save(null),
                  child: const Text('Clear payday'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: valid ? () => save(day) : null,
                child: const Text('Save'),
              ),
            ],
          );
        },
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

    final scheme = Theme.of(context).colorScheme;
    final dates = MaterialLocalizations.of(context);
    final remaining = projectedAfterBills ?? tracked;

    return ListView(
      padding: spendPagePadding,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Expanded(child: SpendPageTitle('Bills & limits')),
            IconButton(
              tooltip: 'Budget settings',
              onPressed: () => _showBudgetSettings(context),
              icon: const Icon(Icons.more_horiz_rounded),
            ),
          ],
        ),
        SpendSummary(
          label: remaining == null ? 'Upcoming bills' : 'After upcoming bills',
          amount: Money.format(remaining ?? upcomingTotal, currency: currency),
          detail: tracked == null
              ? null
              : '${Money.format(tracked, currency: currency)} tracked · ${Money.format(upcomingTotal, currency: currency)} due',
          warning: remaining != null && remaining < 0,
        ),
        const SizedBox(height: 24),
        SpendSectionLabel(
          'Upcoming',
          action: TextButton.icon(
            onPressed: () => _showAddBillDialog(context),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add bill'),
          ),
        ),
        SpendGroup(
          children: [
            if (upcomingBills.isEmpty)
              const ListTile(
                leading: Icon(Icons.event_available_outlined),
                title: Text('No upcoming bills'),
              )
            else
              for (final bill in upcomingBills)
                SpendActionRow(
                  bill.title,
                  Icons.event_note_outlined,
                  detail:
                      'Due ${dates.formatShortMonthDay(bill.dueDate.toLocal())} · ${Money.format(bill.amountMinor, currency: bill.currency)}',
                  onTap: () => _showPayBillDialog(context, bill),
                ),
          ],
        ),
        if (paidBills.isNotEmpty) ...[
          const SizedBox(height: 24),
          const SpendSectionLabel('Paid'),
          SpendGroup(
            children: [
              for (final bill in paidBills)
                ListTile(
                  leading: Icon(
                    Icons.check_circle_outline,
                    color: scheme.primary,
                  ),
                  title: Text(bill.title),
                  subtitle: Text(
                    Money.format(bill.amountMinor, currency: bill.currency),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        SpendSectionLabel(
          'Category limits',
          action: TextButton.icon(
            onPressed: () => _showAddLimitDialog(context),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add limit'),
          ),
        ),
        SpendGroup(
          children: [
            if (limitStatuses.isEmpty)
              const ListTile(
                leading: Icon(Icons.pie_chart_outline),
                title: Text('No limits yet'),
              )
            else
              for (final status in limitStatuses)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${status.limit.category} · ${status.limit.period == BudgetPeriod.weekly ? 'Weekly' : 'Monthly'}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: (status.spentMinor / status.limit.limitMinor)
                            .clamp(0.0, 1.0),
                        color: status.remainingMinor < 0
                            ? scheme.error
                            : scheme.primary,
                      ),
                      const SizedBox(height: 8),
                      SpendNote(
                        '${Money.format(status.spentMinor, currency: status.limit.currency)} of ${Money.format(status.limit.limitMinor, currency: status.limit.currency)}'
                        ' · ${Money.format(status.remainingMinor.abs(), currency: status.limit.currency)} ${status.remainingMinor < 0 ? 'over' : 'left'}',
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ],
    );
  }
}
