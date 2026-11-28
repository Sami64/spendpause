import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'bill_limit_dialogs.dart';
import 'local_ai_setup.dart';
import 'receipt_import_prompt.dart';
import 'setup_art.dart';
import 'spend_appearance_picker.dart';
import 'spend_style.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

enum _SetupStep { welcome, account, appearance, localAi, wallet }

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const _currencies = {
    'GHS': 'Ghana cedi',
    'USD': 'US dollar',
    'EUR': 'Euro',
    'GBP': 'Pound sterling',
  };
  static const _names = {
    AccountType.bank: 'Bank',
    AccountType.momo: 'MoMo',
    AccountType.cash: 'Cash',
  };

  final _balances = {
    for (final type in AccountType.values) type: TextEditingController(),
  };
  late final _balanceChanges = Listenable.merge(_balances.values);
  final List<BillObligation> _initialBills = [];
  final List<CategoryLimit> _initialLimits = [];
  int? _paydayDay;
  String _currency = 'GHS';
  String? _error;
  _SetupStep _step = _SetupStep.welcome;
  bool _changingAppearance = false;
  bool _importingReceipt = false;
  bool _saving = false;

  @override
  void dispose() {
    for (final controller in _balances.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _goTo(_SetupStep step) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = step;
      _error = null;
    });
  }

  Future<void> _authenticate({required bool create}) async {
    final signedIn = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _SetupAuthDialog(controller: widget.controller, create: create),
    );
    if (mounted && signedIn == true) _goTo(_SetupStep.appearance);
  }

  Future<void> _changeAppearance(SpendAppearance value) async {
    setState(() {
      _changingAppearance = true;
      _error = null;
    });
    try {
      await widget.controller.setAppearance(value);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Couldn’t save appearance. Try again.');
      }
    } finally {
      if (mounted) setState(() => _changingAppearance = false);
    }
  }

  Future<void> _pickCurrency() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final currency = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 480),
      backgroundColor: Theme.of(context).colorScheme.surface,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Currency', style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                for (final entry in _currencies.entries)
                  ListTile(
                    dense: false,
                    selected: entry.key == _currency,
                    selectedTileColor: theme.colorScheme.primaryContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    title: Text(entry.value),
                    subtitle: Text(entry.key),
                    trailing: entry.key == _currency
                        ? const Icon(Icons.check_rounded)
                        : null,
                    onTap: () => Navigator.pop(context, entry.key),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (mounted && currency != null) {
      setState(() {
        _currency = currency;
        for (var i = 0; i < _initialBills.length; i++) {
          _initialBills[i] = _initialBills[i].copyWith(currency: currency);
        }
        for (var i = 0; i < _initialLimits.length; i++) {
          final existing = _initialLimits[i];
          _initialLimits[i] = CategoryLimit(
            id: existing.id,
            category: existing.category,
            period: existing.period,
            limitMinor: existing.limitMinor,
            currency: currency,
          );
        }
      });
    }
  }

  Future<void> _configureUpcomingBills() async {
    final choice = await showSpendOptions<bool>(
      context,
      title: 'Upcoming bills',
      options: const [
        (value: true, label: 'Add bill', icon: Icons.add_rounded),
        (value: false, label: 'None right now', icon: Icons.block_outlined),
      ],
    );
    if (!mounted || choice == null) return;
    if (!choice) {
      setState(() => _initialBills.clear());
      return;
    }
    final bill = await showAddBillDialog(context, currency: _currency);
    if (!mounted || bill == null) return;
    setState(() => _initialBills.add(bill));
  }

  Future<void> _configureCategoryLimit() async {
    if (_initialLimits.isNotEmpty) {
      final choice = await showSpendOptions<bool>(
        context,
        title: 'Category limits',
        options: const [
          (value: true, label: 'Add limit', icon: Icons.add_rounded),
          (value: false, label: 'None right now', icon: Icons.block_outlined),
        ],
      );
      if (!mounted || choice == null) return;
      if (!choice) {
        setState(() => _initialLimits.clear());
        return;
      }
    }
    final limit = await showAddLimitDialog(context, currency: _currency);
    if (!mounted || limit == null) return;
    setState(() {
      _initialLimits.removeWhere((item) => item.id == limit.id);
      _initialLimits.add(limit);
    });
  }

  Future<void> _configurePayday() async {
    final result = await showPaydayDialog(context, initialDay: _paydayDay);
    if (!mounted || result == null) return;
    setState(() => _paydayDay = result.cleared ? null : result.day);
  }

  Future<void> _importReceipt() async {
    final outcome = await promptAndCreateReceiptDraft(
      context,
      controller: widget.controller,
      fallbackCurrency: _currency,
      onProcessingStart: () {
        if (!mounted) return;
        setState(() {
          _importingReceipt = true;
          _error = null;
        });
      },
    );
    if (!mounted || outcome == null) return;

    final draft = outcome.draft;
    String? nextError = outcome.errorMessage;
    if (nextError == null && draft != null && draft.amountMinor <= 0) {
      await widget.controller.discardReceiptDraft(draft.id);
      nextError =
          draft.errorMessage ??
          'Could not find an amount on that receipt. Try again or add it later from Home.';
    }
    if (!mounted) return;
    setState(() {
      _importingReceipt = false;
      _error = nextError;
    });
  }

  Future<void> _finish({required bool skip}) async {
    final now = DateTime.now();
    final accounts = <AccountRecord>[];

    if (!skip) {
      for (final entry in _balances.entries) {
        final input = entry.value.text.trim();
        if (input.isEmpty) continue;
        final amount = Money.parse(input, fallbackCurrency: _currency);
        if (amount == null) {
          setState(() => _error = 'Check the ${_names[entry.key]} balance.');
          return;
        }
        accounts.add(
          AccountRecord(
            id: 'acc_${entry.key.name}',
            name: _names[entry.key]!,
            type: entry.key,
            currency: _currency,
            openingBalanceMinor: amount.amountMinor,
            createdAt: now.add(Duration(milliseconds: accounts.length)),
          ),
        );
      }
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.completeOnboarding(
        openingAccounts: accounts,
        initialBills: _initialBills,
        initialLimits: _initialLimits,
        paydayDay: _paydayDay,
        currency: _currency,
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Couldn’t save setup. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final showBack = _step != _SetupStep.welcome;
    final canGoBack =
        showBack && !_saving && !_changingAppearance && !_importingReceipt;
    void back() => _goTo(_SetupStep.values[_step.index - 1]);

    return PopScope(
      canPop: !showBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canGoBack) back();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: showBack
              ? IconButton(
                  tooltip: 'Back',
                  onPressed: canGoBack ? back : null,
                  icon: const BackButtonIcon(),
                )
              : null,
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 20),
              child: Center(
                child: Semantics(
                  label:
                      'Step ${_step.index + 1} of ${_SetupStep.values.length}',
                  child: Row(
                    spacing: 5,
                    children: [
                      for (var i = 0; i < _SetupStep.values.length; i++)
                        Container(
                          width: i == _step.index ? 17 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            color: i <= _step.index
                                ? scheme.primary
                                : scheme.outlineVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: SpendPageTransition(
                slide: true,
                child: ListView(
                  key: ValueKey(_step),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: spendPagePadding,
                  children: switch (_step) {
                    _SetupStep.welcome => _welcome(),
                    _SetupStep.account => _account(),
                    _SetupStep.appearance => _appearance(theme),
                    _SetupStep.localAi => _localAi(),
                    _SetupStep.wallet => _wallet(theme),
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _welcome() => [
    const SizedBox(height: 28),
    const SetupArt(0),
    const SizedBox(height: 16),
    const SpendPageTitle(
      'Pause before you pay.',
      description: 'See what you’ll have left before you buy.',
    ),
    FilledButton.icon(
      key: const Key('onboarding_continue_local'),
      onPressed: () => _goTo(_SetupStep.account),
      label: const Text('Get started'),
      icon: const Icon(Icons.arrow_forward_rounded, size: 19),
      iconAlignment: IconAlignment.end,
    ),
  ];

  List<Widget> _account() {
    final sync = widget.controller.sync;
    return [
      const SpendPageTitle(
        'Your account',
        description: 'Use an account to pair with Chrome.',
      ),
      if (sync.isSignedIn) ...[
        SpendNote('Signed in as ${sync.currentEmail ?? sync.currentUid}'),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('onboarding_account_continue'),
          onPressed: () => _goTo(_SetupStep.appearance),
          child: const Text('Continue'),
        ),
      ] else ...[
        FilledButton(
          key: const Key('onboarding_sign_in'),
          onPressed: () => _authenticate(create: false),
          child: const Text('Sign in'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _authenticate(create: true),
          child: const Text('Create account'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('onboarding_account_continue'),
          onPressed: () => _goTo(_SetupStep.appearance),
          child: const Text('Continue without an account'),
        ),
      ],
    ];
  }

  List<Widget> _appearance(ThemeData theme) => [
    const SpendPageTitle('Choose your theme'),
    SpendGroup(
      children: [
        for (final appearance in SpendAppearance.values)
          ListTile(
            minTileHeight: 56,
            leading: Icon(appearance.icon),
            title: Text(appearance.label),
            subtitle: appearance == SpendAppearance.system
                ? const Text('Match your phone')
                : null,
            selected: appearance == widget.controller.appearance,
            selectedTileColor: theme.colorScheme.primaryContainer,
            trailing: appearance == widget.controller.appearance
                ? const Icon(Icons.check_rounded)
                : null,
            onTap: _changingAppearance
                ? null
                : () => _changeAppearance(appearance),
          ),
      ],
    ),
    if (_error case final message?)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(
          liveRegion: true,
          child: Text(
            message,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      ),
    const SizedBox(height: 20),
    FilledButton(
      key: const Key('onboarding_theme_continue'),
      onPressed: _changingAppearance ? null : () => _goTo(_SetupStep.localAi),
      child: const Text('Continue'),
    ),
  ];

  List<Widget> _localAi() => [
    const SpendPageTitle('On-device AI'),
    LocalAiSetup(
      ai: widget.controller.ai,
      onContinue: () => _goTo(_SetupStep.wallet),
    ),
  ];

  List<Widget> _wallet(ThemeData theme) => [
    SpendPageTitle(
      'What’s in your wallet?',
      description: widget.controller.sync.isSignedIn
          ? 'Add the balances you want to track on this phone.'
          : 'Add the balances you want to track.',
    ),
    AnimatedBuilder(
      animation: _balanceChanges,
      builder: (context, _) {
        var total = 0;
        for (final balance in _balances.values) {
          total +=
              Money.parse(
                balance.text,
                fallbackCurrency: _currency,
              )?.amountMinor ??
              0;
        }
        final scheme = theme.colorScheme;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        'Starting balance',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('onboarding_currency'),
                      onPressed: _saving ? null : _pickCurrency,
                      label: Text(_currency),
                      icon: const Icon(Icons.expand_more_rounded, size: 18),
                      iconAlignment: IconAlignment.end,
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: SpendPageTransition(
                        child: Text(
                          Money.format(total, currency: _currency),
                          key: ValueKey((_currency, total)),
                          style: theme.textTheme.headlineLarge?.copyWith(
                            color: scheme.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    if (MediaQuery.textScalerOf(context).scale(14) <= 19)
                      const SetupArt(1),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
    const SizedBox(height: 12),
    SpendGroup(
      children: [
        for (final entry in _balances.entries)
          _BalanceField(
            key: ValueKey(entry.key),
            type: entry.key,
            label: _names[entry.key]!,
            controller: entry.value,
            enabled: !_saving && !_importingReceipt,
          ),
      ],
    ),
    const SizedBox(height: 12),
    SpendGroup(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _CompactOptionalTile(
                  key: const Key('onboarding_bills_row'),
                  icon: Icons.event_note_outlined,
                  label: 'Upcoming bills',
                  valueText: _initialBills.isEmpty
                      ? 'None right now'
                      : '${_initialBills.length} ${_initialBills.length == 1 ? 'bill' : 'bills'} · ${Money.format(_initialBills.fold(0, (sum, b) => sum + b.amountMinor), currency: _currency)}',
                  onTap: (_saving || _importingReceipt)
                      ? null
                      : _configureUpcomingBills,
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: _CompactOptionalTile(
                  key: const Key('onboarding_limits_row'),
                  icon: Icons.pie_chart_outline,
                  label: 'Category limits',
                  valueText: _initialLimits.isEmpty
                      ? 'No limits yet'
                      : _initialLimits
                            .map(
                              (limit) =>
                                  '${limit.category} ${Money.format(limit.limitMinor, currency: _currency)}',
                            )
                            .join(', '),
                  onTap: (_saving || _importingReceipt)
                      ? null
                      : _configureCategoryLimit,
                ),
              ),
            ],
          ),
        ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _CompactOptionalTile(
                  key: const Key('onboarding_payday_row'),
                  icon: Icons.calendar_today_outlined,
                  label: 'Payday',
                  valueText: _paydayDay == null ? 'Optional' : 'Day $_paydayDay',
                  onTap: (_saving || _importingReceipt)
                      ? null
                      : _configurePayday,
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: _CompactOptionalTile(
                  key: const Key('onboarding_import_receipt_btn'),
                  icon: Icons.receipt_long_outlined,
                  label: 'Import a receipt (optional)',
                  valueText: _importingReceipt
                      ? 'Reading…'
                      : widget.controller.pendingDrafts.isNotEmpty
                      ? '${widget.controller.pendingDrafts.length} draft queued for review on Home'
                      : 'Optional',
                  onTap: (_saving || _importingReceipt)
                      ? null
                      : _importReceipt,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
    if (_error case final message?)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(
          liveRegion: true,
          child: Text(
            message,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      ),
    const SizedBox(height: 20),
    FilledButton(
      key: const Key('onboarding_finish_btn'),
      onPressed: (_saving || _importingReceipt)
          ? null
          : () => _finish(skip: false),
      child: Text(_saving ? 'Saving…' : 'Open SpendPause'),
    ),
    const SizedBox(height: 4),
    TextButton(
      key: const Key('onboarding_skip_balances_switch'),
      onPressed: (_saving || _importingReceipt)
          ? null
          : () => _finish(skip: true),
      child: const Text('Skip for now'),
    ),
  ];
}

class _BalanceField extends StatelessWidget {
  const _BalanceField({
    super.key,
    required this.type,
    required this.label,
    required this.controller,
    required this.enabled,
  });

  final AccountType type;
  final String label;
  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = switch (type) {
      AccountType.bank => Icons.account_balance_outlined,
      AccountType.momo => Icons.phone_android_rounded,
      AccountType.cash => Icons.payments_outlined,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(icon, size: 19, color: theme.colorScheme.primary),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: theme.textTheme.titleMedium)),
          const SizedBox(width: 8),
          Flexible(
            child: Semantics(
              label: '$label balance',
              child: TextField(
                key: ValueKey('onboarding_${type.name}_field'),
                controller: controller,
                enabled: enabled,
                textAlign: TextAlign.end,
                style: theme.textTheme.titleMedium,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: type == AccountType.cash
                    ? TextInputAction.done
                    : TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                decoration: InputDecoration(
                  hintText: '0.00',
                  hintStyle: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  filled: true,
                  fillColor: theme.colorScheme.surfaceContainerLow,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SetupAuthDialog extends StatefulWidget {
  const _SetupAuthDialog({required this.controller, required this.create});

  final SpendPauseController controller;
  final bool create;

  @override
  State<_SetupAuthDialog> createState() => _SetupAuthDialogState();
}

class _SetupAuthDialogState extends State<_SetupAuthDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }

    if (widget.create && _password.text.length < 6) {
      setState(() => _error = 'Use at least 6 characters for your password.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.sync.signIn(
        email: _email.text.trim(),
        password: _password.text,
        createAccount: widget.create,
      );
      if (!mounted) return;
      TextInput.finishAutofillContext();
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = widget.create
            ? 'Couldn’t create an account. Check your details and try again.'
            : 'Couldn’t sign in. Check your details and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(widget.create ? 'Create account' : 'Sign in'),
      scrollable: true,
      content: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            TextField(
              controller: _email,
              enabled: !_busy,
              autofillHints: const [AutofillHints.username],
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            TextField(
              controller: _password,
              enabled: !_busy,
              autofillHints: [
                widget.create
                    ? AutofillHints.newPassword
                    : AutofillHints.password,
              ],
              obscureText: true,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Password'),
            ),
            if (_error case final message?)
              Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(
            widget.create
                ? (_busy ? 'Creating account…' : 'Create account')
                : (_busy ? 'Signing in…' : 'Sign in'),
          ),
        ),
      ],
    ),
  );
}

class _CompactOptionalTile extends StatelessWidget {
  const _CompactOptionalTile({
    super.key,
    required this.icon,
    required this.label,
    required this.valueText,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String valueText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: onTap == null ? scheme.outline : scheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    valueText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
