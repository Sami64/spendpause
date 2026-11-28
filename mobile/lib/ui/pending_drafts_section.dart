import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'log_transaction_screen.dart';

/// Displays unconfirmed receipt drafts queued from camera, screenshots, or SMS/email paste.
class PendingDraftsSection extends StatelessWidget {
  const PendingDraftsSection({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  Widget build(BuildContext context) {
    final drafts = controller.pendingDrafts;
    if (drafts.isEmpty) return const SizedBox.shrink();

    return Column(
      key: const Key('pending_drafts_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Pending receipt drafts (${drafts.length})',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              'Unconfirmed',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.amber.shade900,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Drafts do not affect your tracked balance until you review and confirm payment.',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 8),
        ...drafts.map((draft) {
          final title =
              draft.merchant.trim().isEmpty ? 'Pending receipt draft' : draft.merchant;
          final summary = draft.itemSummary.trim().isNotEmpty
              ? draft.itemSummary.trim()
              : (draft.rawSnippet?.trim() ?? '');
          return Card(
            key: Key('pending_draft_card_${draft.id}'),
            color: Colors.amber.shade50,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${draft.suggestedCategory} · via ${draft.sourceChannel} · ${draft.inferenceSource.receiptBadgeLabel}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        draft.amountMinor > 0
                            ? Money.format(draft.amountMinor, currency: draft.currency)
                            : 'Needs amount',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                  if (summary.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        key: Key('discard_draft_${draft.id}'),
                        onPressed: () => controller.discardReceiptDraft(draft.id),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Discard'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        key: Key('review_draft_${draft.id}'),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => LogTransactionScreen(
                                controller: controller,
                                initialDraft: draft,
                              ),
                            ),
                          );
                        },
                        child: const Text('Review & confirm'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}
