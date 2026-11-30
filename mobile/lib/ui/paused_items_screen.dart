import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/purchase_coach.dart';
import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'check_purchase_screen.dart';
import 'purchase_coach_screen.dart';

enum _PausedFilter { all, waiting, bought }

enum _PausedOverflowAction { setAside, findCheaper, coach, dismiss }

/// Parses potentially pipe-delimited category strings (e.g. `Groceries|Shopping|...`)
/// into a single clean uppercase pill label.
String extractPrimaryCategoryLabel(String rawCategory) {
  final first = rawCategory
      .split('|')
      .map((part) => part.trim())
      .firstWhere((part) => part.isNotEmpty, orElse: () => '');
  return (first.isEmpty ? 'PURCHASE' : first).toUpperCase();
}

/// Formats a live pause countdown such as `23h 14m left`.
String formatPauseCountdown(DateTime remindAt, DateTime now) {
  final diff = remindAt.difference(now);
  if (diff.isNegative || diff.inMinutes <= 0) {
    return 'Ready to decide';
  }
  final hours = diff.inHours;
  final minutes = diff.inMinutes % 60;
  if (hours >= 1) {
    return '${hours}h ${minutes}m left';
  }
  return '${diff.inMinutes}m left';
}

/// Formats item price with crisp spacing after currency marks (e.g. `GH₵ 2.15`).
String formatPausedPrice(int amountMinor, String currency) =>
    Money.format(amountMinor, currency: currency).replaceFirst('GH₵', 'GH₵ ');

class PausedItemsScreen extends StatefulWidget {
  const PausedItemsScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<PausedItemsScreen> createState() => _PausedItemsScreenState();
}

class _PausedItemsScreenState extends State<PausedItemsScreen> {
  _PausedFilter _filter = _PausedFilter.all;
  bool _syncing = false;
  String? _searchingItemId;
  OnlineAlternativesResult? _activeSearch;
  String? _activeSearchTitle;
  Timer? _countdownTicker;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.controller.sync.isSignedIn) {
        unawaited(_pullFromChrome(fromButton: false));
      }
    });
    _countdownTicker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _countdownTicker?.cancel();
    super.dispose();
  }

  Future<void> _pullFromChrome({bool fromButton = true}) async {
    if (_syncing) return;
    if (fromButton) HapticFeedback.selectionClick();
    setState(() => _syncing = true);
    await widget.controller.pullSyncedPausedItemsFromChrome();
    if (mounted) {
      setState(() {
        _syncing = false;
        _now = DateTime.now();
      });
    }
  }

  Future<void> _searchForItem(PausedPurchase item) async {
    HapticFeedback.lightImpact();
    setState(() => _searchingItemId = item.id);
    try {
      final res = await widget.controller.ai.findCheaperOptions(
        productTitle: item.title,
        currency: item.currency,
        currentAmountMinor: item.amountMinor,
      );
      if (!mounted) return;
      setState(() {
        _activeSearch = res;
        _activeSearchTitle = item.title;
      });
    } finally {
      if (mounted) setState(() => _searchingItemId = null);
    }
  }

  Future<void> _markBought(PausedPurchase item) async {
    HapticFeedback.mediumImpact();
    try {
      await widget.controller.updatePausedItemStatus(
        item: item,
        status: PausedItemStatus.bought,
      );
    } on StateError catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _dismissItem(PausedPurchase item) async {
    HapticFeedback.selectionClick();
    await widget.controller.updatePausedItemStatus(
      item: item,
      status: PausedItemStatus.dismissed,
    );
  }

  Future<void> _showGoalDialog(PausedPurchase item) async {
    final amount = await showDialog<({int amountMinor})>(
      context: context,
      builder: (_) => _SetAsideDialog(item: item),
    );
    if (amount == null) return;
    await widget.controller.addGoalContribution(
      item: item,
      contributionMinor: amount.amountMinor,
    );
  }

  Future<void> _openItemMenu(PausedPurchase item) async {
    HapticFeedback.lightImpact();
    final palette = _PausedPalette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final action = await showModalBottomSheet<_PausedOverflowAction>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: reduceMotion
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 360),
              reverseDuration: Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
            ),
      builder: (ctx) => _PausedOverflowSheet(item: item, palette: palette),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _PausedOverflowAction.setAside:
        await _showGoalDialog(item);
      case _PausedOverflowAction.findCheaper:
        await _searchForItem(item);
      case _PausedOverflowAction.coach:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PurchaseCoachScreen(
              facts: PurchaseCoachFacts(
                controller: widget.controller,
                amountMinor: item.amountMinor,
                currency: item.currency.toUpperCase(),
                category: item.category,
                selectedPausedId: item.id,
              ),
            ),
          ),
        );
      case _PausedOverflowAction.dismiss:
        await _dismissItem(item);
    }
  }

  List<PausedPurchase> _applyFilter(List<PausedPurchase> items) =>
      switch (_filter) {
        _PausedFilter.all => items,
        _PausedFilter.waiting =>
          items.where((i) => i.status == PausedItemStatus.waiting).toList(),
        _PausedFilter.bought =>
          items.where((i) => i.status == PausedItemStatus.bought).toList(),
      };

  @override
  Widget build(BuildContext context) {
    final palette = _PausedPalette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final allItems = widget.controller.pausedItems;
    final filtered = _applyFilter(allItems);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ColoredBox(
      color: palette.canvas,
      child: ListView(
        padding: EdgeInsets.fromLTRB(20, 10, 20, 28 + bottomInset),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Paused purchases',
                    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      color: palette.textPrimary,
                      letterSpacing: -0.9,
                    ),
                  ),
                ),
              ),
              if (widget.controller.sync.isSignedIn)
                _SpecularIconButton(
                  key: const Key('paused_sync_btn'),
                  tooltip: _syncing ? 'Syncing' : 'Sync',
                  palette: palette,
                  onTap: _syncing ? null : _pullFromChrome,
                  child: _syncing
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.mint,
                          ),
                        )
                      : Icon(Icons.sync_rounded, size: 19, color: palette.mint),
                ),
            ],
          ),
          const SizedBox(height: 16),
          _SegmentedFilterBar(
            selected: _filter,
            palette: palette,
            reduceMotion: reduceMotion,
            onChanged: (next) {
              if (next == _filter) return;
              HapticFeedback.selectionClick();
              setState(() => _filter = next);
            },
          ),
          const SizedBox(height: 16),
          AnimatedSize(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            child: _activeSearch == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _LowerPricesCard(
                      itemTitle: _activeSearchTitle ?? 'Selected item',
                      result: _activeSearch!,
                      palette: palette,
                      onClose: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _activeSearch = null;
                          _activeSearchTitle = null;
                        });
                      },
                    ),
                  ),
          ),
          AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 240),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.02),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: filtered.isEmpty
                ? _EmptyPausedState(
                    key: ValueKey(('empty', _filter, allItems.isEmpty)),
                    hasAnyItems: allItems.isNotEmpty,
                    filter: _filter,
                    palette: palette,
                    onCheckPurchase: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => CheckPurchaseScreen(
                            controller: widget.controller,
                          ),
                        ),
                      );
                    },
                    onShowAll: () {
                      HapticFeedback.selectionClick();
                      setState(() => _filter = _PausedFilter.all);
                    },
                  )
                : Column(
                    key: ValueKey(('list', _filter)),
                    children: [
                      for (var i = 0; i < filtered.length; i++) ...[
                        _PausedPurchaseCard(
                          key: ValueKey(filtered[i].id),
                          item: filtered[i],
                          now: _now,
                          palette: palette,
                          reduceMotion: reduceMotion,
                          isSearching: _searchingItemId == filtered[i].id,
                          onMarkBought: () => _markBought(filtered[i]),
                          onOpenMenu: () => _openItemMenu(filtered[i]),
                          onFindCheaper: () => _searchForItem(filtered[i]),
                        ),
                        if (i < filtered.length - 1) const SizedBox(height: 12),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _PausedPalette {
  const _PausedPalette({
    required this.canvas,
    required this.card,
    required this.elevated,
    required this.mint,
    required this.textPrimary,
    required this.textSecondary,
    required this.specularBorder,
    required this.onMintButton,
    required this.isDark,
  });

  final Color canvas;
  final Color card;
  final Color elevated;
  final Color mint;
  final Color textPrimary;
  final Color textSecondary;
  final Color specularBorder;
  final Color onMintButton;
  final bool isDark;

  factory _PausedPalette.of(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    if (dark) {
      return const _PausedPalette(
        canvas: Color(0xFF0B1410),
        card: Color(0xFF13201A),
        elevated: Color(0xFF1A2C24),
        mint: Color(0xFF6EE7B7),
        textPrimary: Color(0xFFECFDF5),
        textSecondary: Color(0xFF94A89E),
        specularBorder: Color.fromRGBO(167, 243, 208, 0.12),
        onMintButton: Color(0xFF07150F),
        isDark: true,
      );
    }
    return _PausedPalette(
      canvas: scheme.surfaceContainerLow,
      card: scheme.surface,
      elevated: scheme.surfaceContainerHigh,
      mint: scheme.primary,
      textPrimary: scheme.onSurface,
      textSecondary: scheme.onSurfaceVariant,
      specularBorder: scheme.outlineVariant,
      onMintButton: scheme.onPrimary,
      isDark: false,
    );
  }
}

class _SegmentedFilterBar extends StatelessWidget {
  const _SegmentedFilterBar({
    required this.selected,
    required this.palette,
    required this.reduceMotion,
    required this.onChanged,
  });

  final _PausedFilter selected;
  final _PausedPalette palette;
  final bool reduceMotion;
  final ValueChanged<_PausedFilter> onChanged;

  static const _items = [
    (_PausedFilter.all, 'All'),
    (_PausedFilter.waiting, 'Waiting'),
    (_PausedFilter.bought, 'Bought'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segmentWidth = constraints.maxWidth / _items.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                left: segmentWidth * selected.index,
                top: 0,
                bottom: 0,
                width: segmentWidth,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: palette.elevated,
                    shape: ContinuousRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: palette.specularBorder, width: 1),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (filter, label) in _items)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onChanged(filter),
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: selected == filter
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: selected == filter
                                  ? palette.mint
                                  : palette.textSecondary,
                            ),
                            child: Text(label),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PausedPurchaseCard extends StatelessWidget {
  const _PausedPurchaseCard({
    super.key,
    required this.item,
    required this.now,
    required this.palette,
    required this.reduceMotion,
    required this.isSearching,
    required this.onMarkBought,
    required this.onOpenMenu,
    required this.onFindCheaper,
  });

  final PausedPurchase item;
  final DateTime now;
  final _PausedPalette palette;
  final bool reduceMotion;
  final bool isSearching;
  final VoidCallback onMarkBought;
  final VoidCallback onOpenMenu;
  final VoidCallback onFindCheaper;

  @override
  Widget build(BuildContext context) {
    final waiting = item.status == PausedItemStatus.waiting;
    final bought = item.status == PausedItemStatus.bought;
    final categoryLabel = extractPrimaryCategoryLabel(item.category);
    final priceText = formatPausedPrice(item.amountMinor, item.currency);

    return AnimatedContainer(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      decoration: ShapeDecoration(
        color: palette.card,
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: ShapeDecoration(
                      color: palette.elevated,
                      shape: ContinuousRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: palette.specularBorder,
                          width: 1,
                        ),
                      ),
                    ),
                    child: Text(
                      categoryLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Spacer(),
                AnimatedSwitcher(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  child: waiting
                      ? _CountdownBadge(
                          key: const ValueKey('waiting-badge'),
                          label: formatPauseCountdown(item.remindAt, now),
                          palette: palette,
                          reduceMotion: reduceMotion,
                        )
                      : _StatusPill(
                          key: ValueKey(item.status),
                          label: bought ? 'Bought' : 'Dismissed',
                          isMint: bought,
                          palette: palette,
                        ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              priceText,
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: palette.mint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                height: 1.28,
                letterSpacing: -0.2,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              item.goalSetAsideMinor > 0
                  ? '${item.merchant} · ${formatPausedPrice(item.goalSetAsideMinor, item.currency)} set aside'
                  : item.merchant,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: palette.textSecondary),
            ),
            if (waiting) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      key: Key('paused_bought_${item.id}'),
                      onPressed: onMarkBought,
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.mint,
                        foregroundColor: palette.onMintButton,
                        minimumSize: const Size(0, 46),
                        shape: ContinuousRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('Mark as bought'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _SpecularIconButton(
                    key: Key('paused_overflow_${item.id}'),
                    tooltip: 'More options',
                    palette: palette,
                    size: 46,
                    onTap: onOpenMenu,
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: palette.textPrimary,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 6),
            InkWell(
              key: Key('paused_search_${item.id}'),
              borderRadius: BorderRadius.circular(10),
              onTap: isSearching ? null : onFindCheaper,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isSearching)
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.mint,
                        ),
                      )
                    else
                      Icon(Icons.search_rounded, size: 15, color: palette.mint),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        isSearching
                            ? 'Looking for lower prices…'
                            : 'Look for a lower price',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountdownBadge extends StatelessWidget {
  const _CountdownBadge({
    super.key,
    required this.label,
    required this.palette,
    required this.reduceMotion,
  });

  final String label;
  final _PausedPalette palette;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: ShapeDecoration(
        color: palette.elevated,
        shape: StadiumBorder(
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PulsingMintDot(color: palette.mint, reduceMotion: reduceMotion),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    super.key,
    required this.label,
    required this.isMint,
    required this.palette,
  });

  final String label;
  final bool isMint;
  final _PausedPalette palette;

  @override
  Widget build(BuildContext context) {
    final tint = isMint ? palette.mint : palette.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: ShapeDecoration(
        color: palette.elevated,
        shape: StadiumBorder(
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isMint) ...[
            Icon(Icons.check_rounded, size: 13, color: tint),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: tint,
            ),
          ),
        ],
      ),
    );
  }
}

class _PulsingMintDot extends StatefulWidget {
  const _PulsingMintDot({required this.color, required this.reduceMotion});

  final Color color;
  final bool reduceMotion;

  @override
  State<_PulsingMintDot> createState() => _PulsingMintDotState();
}

class _PulsingMintDotState extends State<_PulsingMintDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  Timer? _beatTimer;

  @override
  void initState() {
    super.initState();
    if (!widget.reduceMotion) {
      _beatTimer = Timer.periodic(const Duration(milliseconds: 2200), (_) {
        if (!mounted) return;
        _pulse.forward(from: 0).then((_) {
          if (mounted) _pulse.reverse();
        });
      });
    }
  }

  @override
  void dispose() {
    _beatTimer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final t = _pulse.value;
        final scale = 1.0 + (0.28 * t);
        return Transform.scale(
          scale: scale,
          child: Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color,
              boxShadow: [
                BoxShadow(
                  color: widget.color.withValues(alpha: 0.45 + (0.4 * t)),
                  blurRadius: 6 + (4 * t),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SpecularIconButton extends StatelessWidget {
  const _SpecularIconButton({
    super.key,
    required this.tooltip,
    required this.palette,
    required this.child,
    this.size = 40,
    this.onTap,
  });

  final String tooltip;
  final _PausedPalette palette;
  final Widget child;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: palette.elevated,
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

class _PausedOverflowSheet extends StatelessWidget {
  const _PausedOverflowSheet({required this.item, required this.palette});

  final PausedPurchase item;
  final _PausedPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: palette.textSecondary.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${formatPausedPrice(item.amountMinor, item.currency)} · ${item.merchant}',
            style: TextStyle(
              fontSize: 13,
              color: palette.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 16),
          _SheetActionTile(
            key: Key('sheet_set_aside_${item.id}'),
            icon: Icons.savings_outlined,
            label: 'Set aside funds',
            palette: palette,
            onTap: () {
              HapticFeedback.lightImpact();
              Navigator.pop(context, _PausedOverflowAction.setAside);
            },
          ),
          const SizedBox(height: 8),
          _SheetActionTile(
            key: Key('sheet_lower_price_${item.id}'),
            icon: Icons.search_rounded,
            label: 'Look for a lower price',
            palette: palette,
            onTap: () {
              HapticFeedback.lightImpact();
              Navigator.pop(context, _PausedOverflowAction.findCheaper);
            },
          ),
          const SizedBox(height: 8),
          if (item.status == PausedItemStatus.waiting &&
              item.amountMinor > 0) ...[
            _SheetActionTile(
              icon: Icons.chat_bubble_outline,
              label: 'Ask before you buy',
              palette: palette,
              onTap: () => Navigator.pop(context, _PausedOverflowAction.coach),
            ),
            const SizedBox(height: 8),
          ],
          _SheetActionTile(
            key: Key('sheet_dismiss_${item.id}'),
            icon: Icons.close_rounded,
            label: 'Dismiss item',
            palette: palette,
            destructive: true,
            onTap: () {
              HapticFeedback.lightImpact();
              Navigator.pop(context, _PausedOverflowAction.dismiss);
            },
          ),
        ],
      ),
    );
  }
}

class _SheetActionTile extends StatelessWidget {
  const _SheetActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.palette,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final _PausedPalette palette;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    final color = destructive ? errorColor : palette.textPrimary;
    return Material(
      color: palette.elevated,
      shape: ContinuousRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.specularBorder, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: destructive ? errorColor : palette.mint,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LowerPricesCard extends StatelessWidget {
  const _LowerPricesCard({
    required this.itemTitle,
    required this.result,
    required this.palette,
    required this.onClose,
  });

  final String itemTitle;
  final OnlineAlternativesResult result;
  final _PausedPalette palette;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: ShapeDecoration(
        color: palette.card,
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lower prices',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    Text(
                      itemTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: ShapeDecoration(
                  color: palette.elevated,
                  shape: StadiumBorder(
                    side: BorderSide(color: palette.specularBorder, width: 1),
                  ),
                ),
                child: Text(
                  'Online search',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: palette.mint,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Close',
                onPressed: onClose,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            result.errorMessage ?? result.summaryText,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: palette.textPrimary,
            ),
          ),
          if (result.sources.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final source in result.sources)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SelectableText(
                  '${source.title}\n${source.uri}',
                  style: TextStyle(fontSize: 12, color: palette.mint),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _EmptyPausedState extends StatelessWidget {
  const _EmptyPausedState({
    super.key,
    required this.hasAnyItems,
    required this.filter,
    required this.palette,
    required this.onCheckPurchase,
    required this.onShowAll,
  });

  final bool hasAnyItems;
  final _PausedFilter filter;
  final _PausedPalette palette;
  final VoidCallback onCheckPurchase;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle) = switch ((hasAnyItems, filter)) {
      (true, _PausedFilter.waiting) => (
        'No waiting items',
        'Everything you paused has already been decided.',
      ),
      (true, _PausedFilter.bought) => (
        'No bought items yet',
        'Items you mark as bought will appear here.',
      ),
      _ => ('Nothing on hold', 'Tap “Wait 24 hours” to put a purchase here.'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: palette.specularBorder, width: 1),
        ),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: ShapeDecoration(
              color: palette.elevated,
              shape: CircleBorder(
                side: BorderSide(color: palette.specularBorder, width: 1),
              ),
            ),
            child: Icon(Icons.pause_rounded, size: 28, color: palette.mint),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: palette.textSecondary),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: hasAnyItems ? onShowAll : onCheckPurchase,
            style: FilledButton.styleFrom(
              backgroundColor: palette.mint,
              foregroundColor: palette.onMintButton,
            ),
            child: Text(hasAnyItems ? 'Show all items' : 'Check a purchase'),
          ),
        ],
      ),
    );
  }
}

class _SetAsideDialog extends StatefulWidget {
  const _SetAsideDialog({required this.item});

  final PausedPurchase item;

  @override
  State<_SetAsideDialog> createState() => _SetAsideDialogState();
}

class _SetAsideDialogState extends State<_SetAsideDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    final parsed = Money.parse(
      _ctrl.text,
      fallbackCurrency: widget.item.currency,
    );
    if (parsed == null || parsed.amountMinor <= 0) return;
    Navigator.pop(context, (amountMinor: parsed.amountMinor));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text('Save toward ${widget.item.title}'),
      content: TextField(
        key: const Key('set_aside_amount_field'),
        controller: _ctrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: 'Amount (${widget.item.currency})',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('save_set_aside_btn'),
          onPressed: _save,
          child: const Text('Save amount'),
        ),
      ],
    );
  }
}
