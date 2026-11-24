import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';

class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  BudgetPeriod _period = BudgetPeriod.monthly;

  @override
  Widget build(BuildContext context) {
    final review = widget.controller.reviewFor(_period);
    final currency = review.currency;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SegmentedButton<BudgetPeriod>(
          segments: const [
            ButtonSegment(value: BudgetPeriod.monthly, label: Text('Monthly review')),
            ButtonSegment(value: BudgetPeriod.weekly, label: Text('Weekly review')),
          ],
          selected: {_period},
          onSelectionChanged: (s) => setState(() => _period = s.first),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Period ${review.periodKey}',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                if (review.beginningBalanceMinor != null)
                  _RowStat(
                    label: 'Beginning tracked balance',
                    value: Money.format(review.beginningBalanceMinor!, currency: currency),
                  ),
                _RowStat(
                  label: 'Confirmed inflows',
                  value: '+${Money.format(review.inflowsMinor, currency: currency)}',
                ),
                _RowStat(
                  label: 'Ordinary expenses',
                  value: '-${Money.format(review.ordinaryExpensesMinor, currency: currency)}',
                ),
                _RowStat(
                  label: 'Bills paid',
                  value: '-${Money.format(review.billsPaidMinor, currency: currency)}',
                ),
                const Divider(),
                if (review.closingBalanceMinor != null)
                  _RowStat(
                    label: 'Closing tracked balance (carried forward)',
                    value: Money.format(review.closingBalanceMinor!, currency: currency),
                    bold: true,
                  )
                else
                  _RowStat(
                    label: 'Total confirmed spending',
                    value: Money.format(review.totalOutflowsMinor, currency: currency),
                    bold: true,
                  ),
                const SizedBox(height: 6),
                Text(
                  'Confirmed entries this period: ${review.confirmedCount}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                if (review.previousPeriodExpensesMinor != null) ...[
                  const SizedBox(height: 8),
                  Builder(builder: (_) {
                    final diff =
                        review.totalOutflowsMinor - review.previousPeriodExpensesMinor!;
                    return Text(
                      diff > 0
                          ? 'Spending is ${Money.format(diff, currency: currency)} higher than the prior period.'
                          : 'Spending is ${Money.format(diff.abs(), currency: currency)} lower than the prior period.',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    );
                  }),
                ] else
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Period-over-period comparisons appear once at least two recorded periods exist.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Spending by category (resets to GH₵0 each new period)',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (review.categoryTotalsMinor.isEmpty)
                  const Text('No confirmed expenses recorded in this period yet.')
                else
                  ...review.categoryTotalsMinor.entries.map(
                    (e) => _RowStat(
                      label: e.key,
                      value: Money.format(e.value, currency: currency),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RowStat extends StatelessWidget {
  const _RowStat({
    required this.label,
    required this.value,
    this.bold = false,
  });

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}
