import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'bills_limits_screen.dart';
import 'check_purchase_screen.dart';
import 'log_transaction_screen.dart';
import 'paused_items_screen.dart';
import 'pending_drafts_section.dart';
import 'review_screen.dart';
import 'settings_pairing_screen.dart';
import 'transactions_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tabIndex = 0;
  bool _checkingShare = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkIncomingShare());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkIncomingShare();
    }
  }

  Future<void> _checkIncomingShare() async {
    if (_checkingShare) return;
    _checkingShare = true;
    try {
      final shared = await widget.controller.ai.consumePendingSharedContent();
      if (shared == null || !mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => LogTransactionScreen(
            controller: widget.controller,
            initialSharedText: shared.text,
            initialImagePath: shared.imagePath,
          ),
        ),
      );
    } finally {
      _checkingShare = false;
    }
  }

  Future<void> _showAddAccountDialog(BuildContext context) async {
    final nameCtrl = TextEditingController(text: 'Bank');
    final amountCtrl = TextEditingController();
    var type = AccountType.bank;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Add an account'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Account name'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<AccountType>(
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Type'),
                items: AccountType.values
                    .map((t) => DropdownMenuItem(value: t, child: Text(t.name)))
                    .toList(),
                onChanged: (v) => setModalState(() => type = v ?? type),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Opening balance (${widget.controller.primaryCurrency})',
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
                  fallbackCurrency: widget.controller.primaryCurrency,
                );
                if (parsed == null) return;
                await widget.controller.addOrUpdateAccount(
                  AccountRecord(
                    id: 'acc_${DateTime.now().microsecondsSinceEpoch}',
                    name: nameCtrl.text.trim().isEmpty
                        ? type.name
                        : nameCtrl.text.trim(),
                    type: type,
                    currency: parsed.currency,
                    openingBalanceMinor: parsed.amountMinor,
                    createdAt: DateTime.now(),
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save account'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    final pages = [
      _HomeDashboardTab(
        controller: c,
        onAddAccount: () => _showAddAccountDialog(context),
      ),
      TransactionsScreen(controller: c),
      BillsLimitsScreen(controller: c),
      PausedItemsScreen(controller: c),
      ReviewScreen(controller: c),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('SpendPause'),
        actions: [
          IconButton(
            tooltip: 'Pairing, Sync & Privacy',
            icon: const Icon(Icons.devices_other),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => SettingsPairingScreen(controller: c),
                ),
              );
            },
          ),
        ],
      ),
      body: pages[_tabIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.list_alt), label: 'Transactions'),
          NavigationDestination(icon: Icon(Icons.event_note), label: 'Bills & Limits'),
          NavigationDestination(icon: Icon(Icons.pause_circle_outline), label: 'Paused'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Review'),
        ],
      ),
    );
  }
}

class _HomeDashboardTab extends StatelessWidget {
  const _HomeDashboardTab({
    required this.controller,
    required this.onAddAccount,
  });

  final SpendPauseController controller;
  final VoidCallback onAddAccount;

  @override
  Widget build(BuildContext context) {
    final trackedByCurrency = controller.trackedTotalsByCurrency;
    final expensesByCurrency = controller.expensesByCurrency;
    final upcomingBills = controller.primaryUpcomingBillsMinor;
    final projectedAfterBills = controller.projectedAfterBillsMinor;
    final limits = controller.currentCategoryLimitStatuses();
    final recent = controller.transactions.take(5).toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (controller.isSpendingOnlyMode) ...[
                  const Text('Spending-only mode'),
                  const SizedBox(height: 6),
                  if (expensesByCurrency.isEmpty)
                    Text(
                      '${Money.format(0, currency: controller.primaryCurrency)} spent',
                      key: const Key('home_headline_amount'),
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    )
                  else
                    ...expensesByCurrency.entries.map(
                      (e) => Text(
                        '${Money.format(e.value, currency: e.key)} spent',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: onAddAccount,
                    icon: const Icon(Icons.account_balance_wallet_outlined),
                    label: const Text('Add opening balances'),
                  ),
                ] else ...[
                  ...trackedByCurrency.entries.map(
                    (e) => Text(
                      '${Money.format(e.value, currency: e.key)} tracked',
                      key: e.key == controller.primaryCurrency
                          ? const Key('home_headline_amount')
                          : null,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  if (upcomingBills > 0 && projectedAfterBills != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'After ${Money.format(upcomingBills, currency: controller.primaryCurrency)} upcoming bills: '
                      '${Money.format(projectedAfterBills, currency: controller.primaryCurrency)} projected',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: controller.accounts
                        .map(
                          (a) => Chip(
                            label: Text(
                              '${a.name}: ${Money.format(controller.accountBalances[a.id] ?? 0, currency: a.currency)}',
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('home_log_tx_btn'),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  LogTransactionScreen(controller: controller),
                            ),
                          );
                        },
                        icon: const Icon(Icons.add_circle_outline),
                        label: const Text('Log a transaction'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        key: const Key('home_check_purchase_btn'),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  CheckPurchaseScreen(controller: controller),
                            ),
                          );
                        },
                        icon: const Icon(Icons.pause_circle_outline),
                        label: const Text('Check a purchase'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (controller.pendingDrafts.isNotEmpty) ...[
          const SizedBox(height: 16),
          PendingDraftsSection(controller: controller),
        ],
        if (limits.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Category Limits',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          ...limits.map(
            (s) => Card(
              child: ListTile(
                title: Text('${s.limit.category} (${s.limit.period.name})'),
                subtitle: Text(
                  '${Money.format(s.spentMinor, currency: s.limit.currency)} spent of ${Money.format(s.limit.limitMinor, currency: s.limit.currency)}',
                ),
                trailing: Text(
                  s.remainingMinor >= 0
                      ? '${Money.format(s.remainingMinor, currency: s.limit.currency)} left'
                      : '${Money.format(s.remainingMinor.abs(), currency: s.limit.currency)} over',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: s.remainingMinor < 0
                        ? Colors.red.shade700
                        : Colors.teal.shade800,
                  ),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'Recent confirmed spending',
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (recent.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No confirmed transactions yet. Your history updates only after you confirm a payment.',
              ),
            ),
          )
        else
          ...recent.map(
            (tx) => Card(
              child: ListTile(
                title: Text(tx.merchant),
                subtitle: Text(tx.category),
                trailing: Text(
                  Money.format(tx.amountMinor.abs(), currency: tx.currency),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
