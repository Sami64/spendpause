import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _step = 0; // 0: Create account, 1: Add accounts/balances, 2: Bills & optional limits
  bool _spendingOnly = false;
  bool _noneRightNowBills = true;

  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _bankCtrl = TextEditingController(text: '550');
  final _momoCtrl = TextEditingController(text: '100');
  final _cashCtrl = TextEditingController(text: '50');
  final _billTitleCtrl = TextEditingController();
  final _billAmountCtrl = TextEditingController();
  final _limitAmountCtrl = TextEditingController();
  final _paydayCtrl = TextEditingController();

  String _limitCategory = 'Shopping';
  String _currency = 'GHS';
  String? _authFeedback;
  bool _busy = false;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _bankCtrl.dispose();
    _momoCtrl.dispose();
    _cashCtrl.dispose();
    _billTitleCtrl.dispose();
    _billAmountCtrl.dispose();
    _limitAmountCtrl.dispose();
    _paydayCtrl.dispose();
    super.dispose();
  }

  Future<void> _tryCreateFirebaseAccount() async {
    final email = _emailCtrl.text.trim();
    final pass = _passwordCtrl.text;
    if (email.isEmpty || pass.length < 6) {
      setState(() {
        _authFeedback = 'Enter a valid email and 6+ character password, or continue offline.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _authFeedback = null;
    });
    try {
      await widget.controller.sync.signIn(
        email: email,
        password: pass,
        createAccount: true,
      );
      setState(() {
        _authFeedback = 'Account created. Moving to account balances…';
        _step = 1;
      });
    } catch (e) {
      setState(() {
        _authFeedback = 'Could not create online account now ($e). You can still continue locally.';
      });
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _finishOnboarding() async {
    final now = DateTime.now();
    final accounts = <AccountRecord>[];

    if (!_spendingOnly) {
      final bank = Money.parse(_bankCtrl.text, fallbackCurrency: _currency);
      final momo = Money.parse(_momoCtrl.text, fallbackCurrency: _currency);
      final cash = Money.parse(_cashCtrl.text, fallbackCurrency: _currency);

      if (bank != null) {
        accounts.add(AccountRecord(
          id: 'acc_bank',
          name: 'Bank',
          type: AccountType.bank,
          currency: _currency,
          openingBalanceMinor: bank.amountMinor,
          createdAt: now,
        ));
      }
      if (momo != null) {
        accounts.add(AccountRecord(
          id: 'acc_momo',
          name: 'MoMo',
          type: AccountType.momo,
          currency: _currency,
          openingBalanceMinor: momo.amountMinor,
          createdAt: now.add(const Duration(milliseconds: 1)),
        ));
      }
      if (cash != null) {
        accounts.add(AccountRecord(
          id: 'acc_cash',
          name: 'Cash',
          type: AccountType.cash,
          currency: _currency,
          openingBalanceMinor: cash.amountMinor,
          createdAt: now.add(const Duration(milliseconds: 2)),
        ));
      }
    }

    final bills = <BillObligation>[];
    if (!_noneRightNowBills) {
      final parsedBill = Money.parse(_billAmountCtrl.text, fallbackCurrency: _currency);
      if (parsedBill != null && _billTitleCtrl.text.trim().isNotEmpty) {
        bills.add(BillObligation(
          id: 'bill_${now.microsecondsSinceEpoch}',
          title: _billTitleCtrl.text.trim(),
          amountMinor: parsedBill.amountMinor,
          currency: _currency,
          dueDate: now.add(const Duration(days: 7)),
        ));
      }
    }

    final limits = <CategoryLimit>[];
    final parsedLimit = Money.parse(_limitAmountCtrl.text, fallbackCurrency: _currency);
    if (parsedLimit != null && parsedLimit.amountMinor > 0) {
      limits.add(CategoryLimit(
        id: 'lim_${_limitCategory.toLowerCase()}',
        category: _limitCategory,
        period: BudgetPeriod.monthly,
        limitMinor: parsedLimit.amountMinor,
        currency: _currency,
      ));
    }

    final payday = int.tryParse(_paydayCtrl.text.trim());

    await widget.controller.completeOnboarding(
      openingAccounts: accounts,
      initialBills: bills,
      initialLimits: limits,
      paydayDay: (payday != null && payday >= 1 && payday <= 31) ? payday : null,
      currency: _currency,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('SpendPause Setup'),
        centerTitle: false,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                _StepDot(active: _step == 0, label: '1. Account'),
                const SizedBox(width: 8),
                _StepDot(active: _step == 1, label: '2. Balances'),
                const SizedBox(width: 8),
                _StepDot(active: _step == 2, label: '3. Bills & Limits'),
              ],
            ),
            const SizedBox(height: 20),
            if (_step == 0) ...[
              Text(
                'Create account',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Your financial ledger stays privately on this phone. Sign in only if you want to pair with the SpendPause Chrome extension.',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email (optional for Chrome pairing)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_authFeedback != null) ...[
                const SizedBox(height: 8),
                Text(
                  _authFeedback!,
                  style: TextStyle(color: Theme.of(context).colorScheme.primary),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _tryCreateFirebaseAccount,
                child: const Text('Create account'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('onboarding_continue_local'),
                onPressed: () => setState(() => _step = 1),
                child: const Text('Continue locally without pairing'),
              ),
            ] else if (_step == 1) ...[
              Text(
                'Add an account',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Enter opening balances to see your tracked total, or skip balances to start with spending history only.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _currency,
                decoration: const InputDecoration(
                  labelText: 'Primary currency',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'GHS', child: Text('GHS (GH₵)')),
                  DropdownMenuItem(value: 'USD', child: Text('USD (\$)')),
                  DropdownMenuItem(value: 'EUR', child: Text('EUR (€)')),
                  DropdownMenuItem(value: 'GBP', child: Text('GBP (£)')),
                ],
                onChanged: (v) => setState(() => _currency = v ?? 'GHS'),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                key: const Key('onboarding_skip_balances_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Skip balances — track spending only'),
                subtitle: const Text('You can add account balances anytime later.'),
                value: _spendingOnly,
                onChanged: (v) => setState(() => _spendingOnly = v),
              ),
              if (!_spendingOnly) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const Key('onboarding_bank_field'),
                  controller: _bankCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Bank opening balance ($_currency)',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('onboarding_momo_field'),
                  controller: _momoCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'MoMo opening balance ($_currency)',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('onboarding_cash_field'),
                  controller: _cashCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Cash opening balance ($_currency)',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  OutlinedButton(
                    onPressed: () => setState(() => _step = 0),
                    child: const Text('Back'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const Key('onboarding_next_to_bills'),
                      onPressed: () => setState(() => _step = 2),
                      child: const Text('Next'),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Text(
                'Upcoming bills & optional limits',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    label: Text('None right now'),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text('Add a bill'),
                  ),
                ],
                selected: {_noneRightNowBills},
                onSelectionChanged: (s) =>
                    setState(() => _noneRightNowBills = s.first),
              ),
              if (!_noneRightNowBills) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _billTitleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Bill name (e.g. ECG Prepaid)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _billAmountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Amount ($_currency)',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              const Text(
                'Optional monthly category limit (leave blank to skip)',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _limitCategory,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'Shopping', child: Text('Shopping')),
                        DropdownMenuItem(value: 'Groceries', child: Text('Groceries')),
                        DropdownMenuItem(value: 'Dining', child: Text('Dining')),
                        DropdownMenuItem(value: 'Transport', child: Text('Transport')),
                      ],
                      onChanged: (v) =>
                          setState(() => _limitCategory = v ?? 'Shopping'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _limitAmountCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Limit ($_currency)',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _paydayCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Payday day of month (optional, 1-31)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  OutlinedButton(
                    onPressed: () => setState(() => _step = 1),
                    child: const Text('Back'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const Key('onboarding_finish_btn'),
                      onPressed: _finishOnboarding,
                      child: const Text('Finish setup'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StepDot extends StatelessWidget {
  const _StepDot({required this.active, required this.label});

  final bool active;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
        ),
      ),
    );
  }
}
