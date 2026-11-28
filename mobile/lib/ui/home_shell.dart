import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoIcons, CupertinoTabBar;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'bills_limits_screen.dart';
import 'home_overview.dart';
import 'log_transaction_screen.dart';
import 'paused_items_screen.dart';
import 'review_screen.dart';
import 'settings_pairing_screen.dart';
import 'spend_style.dart';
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

  static const _labels = ['Home', 'Activity', 'Budget', 'Paused', 'Review'];
  static const _icons = [
    Icons.home_outlined,
    Icons.receipt_long_outlined,
    Icons.calendar_today_outlined,
    Icons.pause_circle_outline,
    Icons.bar_chart_outlined,
  ];
  static const _selectedIcons = [
    Icons.home_rounded,
    Icons.receipt_long_rounded,
    Icons.calendar_today_rounded,
    Icons.pause_circle_filled_rounded,
    Icons.bar_chart_rounded,
  ];
  static const _iosIcons = [
    CupertinoIcons.house,
    CupertinoIcons.list_bullet,
    CupertinoIcons.calendar,
    CupertinoIcons.pause_circle,
    CupertinoIcons.chart_bar,
  ];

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
    const accountNames = {
      AccountType.bank: 'Bank',
      AccountType.momo: 'MoMo',
      AccountType.cash: 'Cash',
    };

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Add account'),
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
                    .map(
                      (t) => DropdownMenuItem(
                        value: t,
                        child: Text(accountNames[t]!),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setModalState(() => type = v ?? type),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText:
                      'Starting balance (${widget.controller.primaryCurrency})',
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
                        ? accountNames[type]!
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isApple = theme.platform == TargetPlatform.iOS;
    final largeLabels = MediaQuery.textScalerOf(context).scale(12) > 15.6;

    final page = switch (_tabIndex) {
      0 => HomeOverview(
        controller: c,
        onAddAccount: () => _showAddAccountDialog(context),
        onActivity: () => _selectTab(1),
      ),
      1 => TransactionsScreen(controller: c),
      2 => BillsLimitsScreen(controller: c),
      3 => PausedItemsScreen(controller: c),
      _ => ReviewScreen(controller: c),
    };
    final content = SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SpendPageTransition(
            child: KeyedSubtree(key: ValueKey(_tabIndex), child: page),
          ),
        ),
      ),
    );

    final settings = IconButton(
      tooltip: 'Settings',
      icon: Icon(isApple ? CupertinoIcons.settings : Icons.settings_outlined),
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => SettingsPairingScreen(controller: c)),
      ),
    );
    final expanded = MediaQuery.sizeOf(context).width >= 760;
    return Scaffold(
      appBar: AppBar(
        title: const SpendWordmark(),
        centerTitle: false,
        actions: [settings, const SizedBox(width: 8)],
      ),
      body: expanded
          ? Row(
              children: [
                SafeArea(
                  top: false,
                  child: NavigationRail(
                    selectedIndex: _tabIndex,
                    onDestinationSelected: _selectTab,
                    backgroundColor: scheme.surface,
                    indicatorColor: scheme.primaryContainer,
                    labelType: NavigationRailLabelType.all,
                    destinations: [
                      for (var i = 0; i < _labels.length; i++)
                        NavigationRailDestination(
                          icon: Icon(_icons[i]),
                          selectedIcon: Icon(
                            _selectedIcons[i],
                            color: scheme.primary,
                          ),
                          label: Text(_labels[i]),
                        ),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: content),
              ],
            )
          : content,
      bottomNavigationBar: expanded
          ? null
          : _FloatingTabDock(
              child: isApple
                  ? CupertinoTabBar(
                      border: const Border(),
                      height: 60,
                      currentIndex: _tabIndex,
                      onTap: _selectTab,
                      backgroundColor: scheme.surface,
                      activeColor: scheme.primary,
                      inactiveColor: scheme.onSurfaceVariant,
                      items: [
                        for (var i = 0; i < _labels.length; i++)
                          BottomNavigationBarItem(
                            icon: Icon(_iosIcons[i]),
                            label: _labels[i],
                          ),
                      ],
                    )
                  : NavigationBar(
                      selectedIndex: _tabIndex,
                      onDestinationSelected: _selectTab,
                      labelBehavior: largeLabels
                          ? NavigationDestinationLabelBehavior.onlyShowSelected
                          : NavigationDestinationLabelBehavior.alwaysShow,
                      destinations: [
                        for (var i = 0; i < _labels.length; i++)
                          NavigationDestination(
                            icon: Icon(_icons[i]),
                            selectedIcon: Icon(
                              _selectedIcons[i],
                              color: scheme.primary,
                            ),
                            label: _labels[i],
                          ),
                      ],
                    ),
            ),
    );
  }

  void _selectTab(int index) {
    if (index == _tabIndex) return;
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      HapticFeedback.selectionClick();
    }
    setState(() => _tabIndex = index);
  }
}

class _FloatingTabDock extends StatelessWidget {
  const _FloatingTabDock({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final border = BorderRadius.circular(26);
    final dark = scheme.brightness == Brightness.dark;

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      child: Padding(
        padding: const EdgeInsets.only(top: 5, bottom: 5),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 478),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: border,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? .32 : .12),
                    blurRadius: 18,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: border,
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: ClipRRect(borderRadius: border, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
