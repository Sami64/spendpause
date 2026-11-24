import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';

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
    setState(() => _syncing = false);
  }

  Future<void> _searchForItem(PausedPurchase item) async {
    final res = await widget.controller.ai.findCheaperOptions(
      productTitle: item.title,
      currency: item.currency,
      currentAmountMinor: item.amountMinor,
    );
    setState(() => _activeSearch = res);
  }

  Future<void> _showGoalDialog(PausedPurchase item) async {
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Set aside toward "${item.title}"'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Actual amount set aside (${item.currency})',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final parsed = Money.parse(ctrl.text, fallbackCurrency: item.currency);
              if (parsed == null || parsed.amountMinor <= 0) return;
              await widget.controller.addGoalContribution(
                item: item,
                contributionMinor: parsed.amountMinor,
              );
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Record set-aside'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.controller.pausedItems;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Paused Purchases',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            OutlinedButton.icon(
              onPressed: _syncing ? null : _pullFromChrome,
              icon: const Icon(Icons.sync),
              label: Text(_syncing ? 'Syncing…' : 'Sync Chrome items'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'Deferred items stay visible here and never reduce your tracked balance until you confirm a purchase.',
        ),
        const SizedBox(height: 12),
        if (_activeSearch != null)
          Card(
            color: Colors.blue.shade50,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: const [
                      Text('Alternatives', style: TextStyle(fontWeight: FontWeight.bold)),
                      Chip(label: Text('Online search')),
                    ],
                  ),
                  Text(
                    _activeSearch!.errorMessage ?? _activeSearch!.summaryText,
                  ),
                  ..._activeSearch!.sources.map((s) => Text('${s.title} — ${s.uri}')),
                ],
              ),
            ),
          ),
        if (items.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'No paused purchases yet. Tap "Wait 24 hours" from Check a purchase or the Chrome checkout card.',
              ),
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
                        Chip(label: Text(item.status.name)),
                      ],
                    ),
                    Text(
                      '${Money.format(item.amountMinor, currency: item.currency)} · ${item.merchant} · ${item.category}',
                    ),
                    Text(
                      'From ${item.sourceClient} · ${item.inferenceSource.purchaseCheckBadgeLabel}',
                      style: const TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                    if (item.goalSetAsideMinor > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Set aside so far: ${Money.format(item.goalSetAsideMinor, currency: item.currency)}',
                          style: TextStyle(
                            color: Colors.teal.shade800,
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
                            onPressed: () => widget.controller.updatePausedItemStatus(
                              item: item,
                              status: PausedItemStatus.bought,
                            ),
                            child: const Text('Confirm bought'),
                          ),
                          OutlinedButton(
                            onPressed: () => widget.controller.updatePausedItemStatus(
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
                          label: const Text('Find a cheaper option'),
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
