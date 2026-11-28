import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'check_purchase_screen.dart';
import 'log_transaction_screen.dart';
import 'pending_drafts_section.dart';
import 'spend_style.dart';

class HomeOverview extends StatelessWidget {
  const HomeOverview({
    super.key,
    required this.controller,
    required this.onAddAccount,
    required this.onActivity,
  });

  final SpendPauseController controller;
  final VoidCallback onAddAccount;
  final VoidCallback onActivity;

  Future<void> _showAccounts(BuildContext context) async {
    final addAccount = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (context) {
        final balances = controller.accountBalances;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SectionTitle(
                  'Accounts',
                  action: TextButton.icon(
                    onPressed: () => Navigator.pop(context, true),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add account'),
                  ),
                ),
                _OverviewGroup(
                  children: [
                    for (final account in controller.accounts)
                      _OverviewRow(
                        icon: switch (account.type) {
                          AccountType.bank => Icons.account_balance_outlined,
                          AccountType.momo => Icons.phone_android_rounded,
                          AccountType.cash => Icons.payments_outlined,
                        },
                        label: account.name,
                        value: Money.format(
                          balances[account.id] ?? 0,
                          currency: account.currency,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (context.mounted && addAccount == true) onAddAccount();
  }

  @override
  Widget build(BuildContext context) {
    final recent = controller.transactions.take(3).toList();

    final check = FilledButton.icon(
      key: const Key('home_check_purchase_btn'),
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CheckPurchaseScreen(controller: controller),
        ),
      ),
      icon: const Icon(Icons.pause_circle_outline, size: 21),
      label: const Text('Check purchase'),
    );
    final log = FilledButton.tonalIcon(
      key: const Key('home_log_tx_btn'),
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => LogTransactionScreen(controller: controller),
        ),
      ),
      icon: const Icon(Icons.add_rounded, size: 22),
      label: const Text('Log transaction'),
    );

    return ListView(
      key: const PageStorageKey('home-overview'),
      padding: spendPagePadding,
      children: [
        const SpendPageTitle('Overview'),
        _BalanceCard(controller: controller),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final labelSize = MediaQuery.textScalerOf(context).scale(14);
            if (constraints.maxWidth < 326 || labelSize > 17) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [check, const SizedBox(height: 8), log],
              );
            }
            return Row(
              children: [
                Expanded(child: check),
                const SizedBox(width: 8),
                Expanded(child: log),
              ],
            );
          },
        ),
        if (controller.pendingDrafts.isNotEmpty) ...[
          const SizedBox(height: 16),
          PendingDraftsSection(controller: controller),
        ],
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 22),
          _SectionTitle(
            'Recent activity',
            action: TextButton(
              onPressed: onActivity,
              child: const Text('See all'),
            ),
          ),
          _OverviewGroup(
            children: [
              for (final transaction in recent)
                _OverviewRow(
                  icon: Icons.receipt_long_outlined,
                  label: transaction.merchant,
                  detail: transaction.category,
                  value: Money.format(
                    transaction.amountMinor.abs(),
                    currency: transaction.currency,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        SpendGroup(
          children: [
            if (controller.accounts.isEmpty)
              SpendActionRow(
                'Add a balance',
                Icons.account_balance_wallet_outlined,
                onTap: onAddAccount,
              )
            else
              SpendActionRow(
                'Accounts',
                Icons.account_balance_wallet_outlined,
                onTap: () => _showAccounts(context),
              ),
          ],
        ),
      ],
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.controller});

  final SpendPauseController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = controller.primaryCurrency;
    final totals = controller.trackedTotalsByCurrency;
    final spendingOnly = controller.isSpendingOnlyMode;
    final spending = controller
        .reviewFor(BudgetPeriod.monthly)
        .totalOutflowsMinor;
    final headlineCurrency = totals.containsKey(currency) || totals.isEmpty
        ? currency
        : totals.keys.first;
    final headline = Money.format(
      spendingOnly ? spending : totals[headlineCurrency] ?? 0,
      currency: headlineCurrency,
    ).replaceFirst('GH₵', 'GH₵\u00a0');
    final afterBills = controller.projectedAfterBillsMinor;
    final hasBills =
        controller.primaryUpcomingBillsMinor > 0 && afterBills != null;
    final headlineStyle = theme.textTheme.headlineLarge?.copyWith(
      color: Colors.white,
      fontSize: 44,
      fontFeatures: const [FontFeature.tabularFigures()],
      letterSpacing: -1.5,
    );
    final caption = theme.textTheme.bodyMedium?.copyWith(color: spendMint);
    final value = theme.textTheme.titleMedium?.copyWith(color: Colors.white);

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: ColoredBox(
        color: spendCard,
        child: CustomPaint(
          painter: const _BalanceLines(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  spendingOnly ? 'Spending this month' : 'Tracked balance',
                  style: caption,
                ),
                const SizedBox(height: 4),
                SpendPageTransition(
                  child: Text(
                    headline,
                    key: ValueKey(headline),
                    style: headlineStyle,
                  ),
                ),
                if (!spendingOnly) ...[
                  const SizedBox(height: 18),
                  const Divider(color: Color(0xFF427461)),
                  const SizedBox(height: 13),
                  Wrap(
                    spacing: 28,
                    runSpacing: 12,
                    children: [
                      _BalanceDetail(
                        'Spent this month',
                        Money.format(spending, currency: currency),
                        caption,
                        value,
                      ),
                      if (hasBills)
                        _BalanceDetail(
                          'After upcoming bills',
                          Money.format(afterBills, currency: currency),
                          caption,
                          value,
                        ),
                      for (final entry in totals.entries)
                        if (entry.key != headlineCurrency)
                          _BalanceDetail(
                            entry.key,
                            Money.format(entry.value, currency: entry.key),
                            caption,
                            value,
                          ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BalanceDetail extends StatelessWidget {
  const _BalanceDetail(
    this.label,
    this.value,
    this.labelStyle,
    this.valueStyle,
  );

  final String label;
  final String value;
  final TextStyle? labelStyle;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: labelStyle),
      const SizedBox(height: 3),
      Text(value, style: valueStyle),
    ],
  );
}

class _BalanceLines extends CustomPainter {
  const _BalanceLines();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF306950)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final center = Offset(size.width - 6, 18);
    for (final radius in [36.0, 51.0, 66.0, 81.0, 96.0]) {
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_BalanceLines oldDelegate) => false;
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class _OverviewGroup extends StatelessWidget {
  const _OverviewGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(indent: 56),
          children[i],
        ],
      ],
    ),
  );
}

class _OverviewRow extends StatelessWidget {
  const _OverviewRow({
    required this.icon,
    required this.label,
    required this.value,
    this.detail,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          _RowIcon(icon),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.titleMedium),
                if (detail != null)
                  Text(
                    detail!,
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.titleMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RowIcon extends StatelessWidget {
  const _RowIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 18, color: scheme.primary),
    );
  }
}
