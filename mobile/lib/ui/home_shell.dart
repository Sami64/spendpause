import 'dart:ui';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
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
      bottom: _tabIndex != 3,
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
      extendBody: !expanded,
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
          : _FrostedBottomNavBar(
              selectedIndex: _tabIndex,
              labels: _labels,
              icons: _icons,
              selectedIcons: _selectedIcons,
              iosIcons: _iosIcons,
              isApple: isApple,
              compactLabels: largeLabels,
              onSelect: _selectTab,
            ),
    );
  }

  void _selectTab(int index) {
    if (index == _tabIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _tabIndex = index);
  }
}

class _FrostedBottomNavBar extends StatelessWidget {
  const _FrostedBottomNavBar({
    required this.selectedIndex,
    required this.labels,
    required this.icons,
    required this.selectedIcons,
    required this.iosIcons,
    required this.isApple,
    required this.compactLabels,
    required this.onSelect,
  });

  final int selectedIndex;
  final List<String> labels;
  final List<IconData> icons;
  final List<IconData> selectedIcons;
  final List<IconData> iosIcons;
  final bool isApple;
  final bool compactLabels;
  final ValueChanged<int> onSelect;

  static const _iosSelectedIcons = [
    CupertinoIcons.house_fill,
    CupertinoIcons.list_bullet,
    CupertinoIcons.calendar,
    CupertinoIcons.pause_circle_fill,
    CupertinoIcons.chart_bar_fill,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final barBg = (dark ? const Color(0xFF0B1410) : scheme.surface).withValues(
      alpha: dark ? 0.78 : 0.86,
    );
    final hairline = dark
        ? const Color.fromRGBO(167, 243, 208, 0.12)
        : scheme.outlineVariant;
    final activeColor = dark ? const Color(0xFF6EE7B7) : scheme.primary;
    final inactiveColor = dark
        ? const Color(0xFF94A89E)
        : scheme.onSurfaceVariant;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: barBg,
            border: Border(top: BorderSide(color: hairline, width: 1)),
          ),
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: _FrostedNavItem(
                        label: labels[i],
                        icon: isApple ? iosIcons[i] : icons[i],
                        selectedIcon: isApple
                            ? _iosSelectedIcons[i]
                            : selectedIcons[i],
                        selected: i == selectedIndex,
                        activeColor: activeColor,
                        inactiveColor: inactiveColor,
                        showLabel: !compactLabels || i == selectedIndex,
                        reduceMotion: reduceMotion,
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FrostedNavItem extends StatelessWidget {
  const _FrostedNavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.activeColor,
    required this.inactiveColor,
    required this.showLabel,
    required this.reduceMotion,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final Color activeColor;
  final Color inactiveColor;
  final bool showLabel;
  final bool reduceMotion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? activeColor : inactiveColor;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        splashColor: activeColor.withValues(alpha: 0.12),
        highlightColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedSwitcher(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: Tween<double>(begin: 0.86, end: 1.0).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: Icon(
                  selected ? selectedIcon : icon,
                  key: ValueKey((label, selected)),
                  size: 22,
                  color: color,
                ),
              ),
              if (showLabel) ...[
                const SizedBox(height: 3),
                AnimatedDefaultTextStyle(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    letterSpacing: selected ? -0.1 : 0.0,
                    color: color,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              const SizedBox(height: 3),
              AnimatedContainer(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: selected ? 5 : 0,
                height: 4,
                decoration: BoxDecoration(
                  color: selected ? activeColor : Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: activeColor.withValues(alpha: 0.7),
                            blurRadius: 8,
                            spreadRadius: 0.5,
                          ),
                        ]
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
