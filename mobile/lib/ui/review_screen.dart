import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'spend_style.dart';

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
    final periodName = _period == BudgetPeriod.monthly ? 'month' : 'week';

    final prior = review.previousPeriodExpensesMinor;
    final difference = prior == null ? null : review.totalOutflowsMinor - prior;
    final categories = review.categoryTotalsMinor.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return ListView(
      padding: spendPagePadding,
      children: [
        const SpendPageTitle('Spending review'),
        SegmentedButton<BudgetPeriod>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: BudgetPeriod.monthly, label: Text('Month')),
            ButtonSegment(value: BudgetPeriod.weekly, label: Text('Week')),
          ],
          selected: {_period},
          onSelectionChanged: (selection) =>
              setState(() => _period = selection.first),
        ),
        const SizedBox(height: 16),
        SpendSummary(
          label: 'Spent this $periodName',
          amount: Money.format(review.totalOutflowsMinor, currency: currency),
          detail: difference == null
              ? null
              : difference == 0
              ? 'Same as last $periodName'
              : '${Money.format(difference.abs(), currency: currency)} ${difference > 0 ? 'more' : 'less'} than last $periodName',
        ),
        const SizedBox(height: 26),
        const SpendSectionLabel('Where it went'),
        SpendGroup(
          children: [
            if (categories.isEmpty)
              const ListTile(
                leading: Icon(Icons.pie_chart_outline),
                title: Text('No spending yet'),
              )
            else
              for (final entry in categories)
                _RowStat(
                  label: entry.key,
                  value: Money.format(entry.value, currency: currency),
                ),
          ],
        ),
        const SizedBox(height: 26),
        const SpendSectionLabel('Balance breakdown'),
        SpendGroup(
          children: [
            if (review.beginningBalanceMinor case final start?)
              _RowStat(
                label: 'Opening balance',
                value: Money.format(start, currency: currency),
              ),
            _RowStat(
              label: 'Money in',
              value: Money.format(review.inflowsMinor, currency: currency),
            ),
            _RowStat(
              label: 'Other spending',
              value: Money.format(
                review.ordinaryExpensesMinor,
                currency: currency,
              ),
            ),
            _RowStat(
              label: 'Bills paid',
              value: Money.format(review.billsPaidMinor, currency: currency),
            ),
            if (review.closingBalanceMinor case final end?)
              _RowStat(
                label: 'Closing balance',
                value: Money.format(end, currency: currency),
                bold: true,
              ),
          ],
        ),
      ],
    );
  }
}

class _RowStat extends StatelessWidget {
  const _RowStat({required this.label, required this.value, this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(value, style: style, textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }
}
