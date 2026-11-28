import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'check_purchase_screen.dart';
import 'spend_style.dart';

class PausedItemsScreen extends StatefulWidget {
  const PausedItemsScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<PausedItemsScreen> createState() => _PausedItemsScreenState();
}

class _PausedItemsScreenState extends State<PausedItemsScreen> {
  bool _syncing = false;
  OnlineAlternativesResult? _activeSearch;

  Future<void> _pullFromChrome() async {
    setState(() => _syncing = true);
    await widget.controller.pullSyncedPausedItemsFromChrome();
    if (mounted) setState(() => _syncing = false);
  }

  Future<void> _searchForItem(PausedPurchase item) async {
    final res = await widget.controller.ai.findCheaperOptions(
      productTitle: item.title,
      currency: item.currency,
      currentAmountMinor: item.amountMinor,
    );
    if (mounted) setState(() => _activeSearch = res);
  }

  Future<void> _showGoalDialog(PausedPurchase item) async {
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Save toward ${item.title}'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Amount (${item.currency})'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final parsed = Money.parse(
                ctrl.text,
                fallbackCurrency: item.currency,
              );
              if (parsed == null || parsed.amountMinor <= 0) return;
              await widget.controller.addGoalContribution(
                item: item,
                contributionMinor: parsed.amountMinor,
              );
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save amount'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.controller.pausedItems;
    final theme = Theme.of(context);
    return ListView(
      padding: spendPagePadding,
      children: [
        const SpendPageTitle('Paused purchases'),
        if (widget.controller.sync.isSignedIn)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _syncing ? null : _pullFromChrome,
              icon: const Icon(Icons.sync),
              label: Text(_syncing ? 'Syncing…' : 'Sync with Chrome'),
            ),
          ),
        if (_activeSearch != null)
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: const [
                      Text(
                        'Lower prices',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Chip(label: Text('Online search')),
                    ],
                  ),
                  Text(
                    _activeSearch!.errorMessage ?? _activeSearch!.summaryText,
                  ),
                  ..._activeSearch!.sources.map(
                    (s) => SelectableText('${s.title}\n${s.uri}'),
                  ),
                ],
              ),
            ),
          ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 29,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  foregroundColor: theme.colorScheme.onPrimaryContainer,
                  child: const Icon(Icons.pause_rounded, size: 30),
                ),
                const SizedBox(height: 14),
                Text('Nothing on hold', style: theme.textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  'Tap “Wait 24 hours” to put a purchase here.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) =>
                          CheckPurchaseScreen(controller: widget.controller),
                    ),
                  ),
                  child: const Text('Check a purchase'),
                ),
              ],
            ),
          )
        else
          ...items.map(
            (item) => Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            item.title,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        Chip(
                          label: Text(switch (item.status) {
                            PausedItemStatus.waiting => 'Waiting',
                            PausedItemStatus.bought => 'Bought',
                            PausedItemStatus.dismissed => 'Dismissed',
                          }),
                        ),
                      ],
                    ),
                    Text(
                      '${Money.format(item.amountMinor, currency: item.currency)} · ${item.merchant} · ${item.category}',
                    ),
                    Text(
                      '${item.sourceClient == 'chrome' ? 'From Chrome' : 'From the app'} · ${item.inferenceSource.purchaseCheckBadgeLabel}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (item.goalSetAsideMinor > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${Money.format(item.goalSetAsideMinor, currency: item.currency)} set aside',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (item.status == PausedItemStatus.waiting) ...[
                          FilledButton.tonal(
                            onPressed: () =>
                                widget.controller.updatePausedItemStatus(
                                  item: item,
                                  status: PausedItemStatus.bought,
                                ),
                            child: const Text('Mark as bought'),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                widget.controller.updatePausedItemStatus(
                                  item: item,
                                  status: PausedItemStatus.dismissed,
                                ),
                            child: const Text('Dismiss'),
                          ),
                          OutlinedButton(
                            onPressed: () => _showGoalDialog(item),
                            child: const Text('Set aside'),
                          ),
                        ],
                        TextButton.icon(
                          onPressed: () => _searchForItem(item),
                          icon: const Icon(Icons.search, size: 16),
                          label: const Text('Look for a lower price'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
