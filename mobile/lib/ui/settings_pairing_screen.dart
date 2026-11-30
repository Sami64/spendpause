import 'base_currency_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import 'local_ai_setup.dart';
import 'spend_appearance_picker.dart';
import 'spend_style.dart';

class SettingsPairingScreen extends StatefulWidget {
  const SettingsPairingScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<SettingsPairingScreen> createState() => _SettingsPairingScreenState();
}

class _SettingsPairingScreenState extends State<SettingsPairingScreen> {
  SpendPauseController get controller => widget.controller;

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));
  }

  Future<void> _editReceiptEmail(BuildContext context) async {
    var email = controller.connectedEmailAddress ?? '';
    final result = await showDialog<({String? address})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: const Text('Receipt email'),
          content: TextFormField(
            initialValue: email,
            autocorrect: false,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email address',
              helperText: 'Saved on this phone.',
            ),
            onChanged: (value) => update(() => email = value),
          ),
          actions: [
            if (controller.emailImportConnected)
              TextButton(
                onPressed: () => Navigator.pop(context, (address: null)),
                child: const Text('Remove'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: email.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, (address: email.trim())),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    await controller.setEmailImportConnection(
      connected: result.address != null,
      emailAddress: result.address,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => SpendForm(
        title: 'Settings',
        children: [
          SpendGroup(
            children: [
              SpendAppearancePicker(controller: controller),
              SpendActionRow(
                'Base currency',
                Icons.currency_exchange,
                detail: controller.primaryCurrency,
                onTap: () async {
                  final currency = await showBaseCurrencyPicker(
                    context, controller.primaryCurrency,
                  );
                  if (currency == null) return;
                  await controller.setPrimaryCurrency(currency);
                },
              ),
              SpendActionRow(
                'On-device AI',
                Icons.memory_rounded,
                onTap: () => _open(
                  context,
                  Scaffold(
                    appBar: AppBar(),
                    body: SpendForm(
                      title: 'On-device AI',
                      children: [
                        LocalAiSetup(ai: controller.ai),
                        ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) => SwitchListTile(
                            title: const Text('Use cloud AI when needed'),
                            subtitle: const Text(
                              'Only cleaned checkout text is shared. Receipt photos ask for permission separately.',
                            ),
                            value: controller.cloudFallbackOptIn,
                            onChanged: controller.setCloudFallbackOptIn,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          SpendGroup(
            children: [
              SpendActionRow(
                'Chrome pairing',
                Icons.devices_outlined,
                detail: controller.sync.isSignedIn
                    ? 'Signed in'
                    : 'Sign in to pair',
                onTap: () async {
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) =>
                          _ChromePairingSettings(controller: controller),
                    ),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SpendActionRow(
                'Receipt email',
                Icons.mail_outline,
                detail: controller.connectedEmailAddress,
                onTap: () => _editReceiptEmail(context),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _ChromePairingSettings extends StatefulWidget {
  const _ChromePairingSettings({required this.controller});

  final SpendPauseController controller;

  @override
  State<_ChromePairingSettings> createState() => _ChromePairingSettingsState();
}

class _ChromePairingSettingsState extends State<_ChromePairingSettings> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  String? _status;
  bool _busy = false;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _signIn({required bool create}) async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await widget.controller.sync.signIn(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
        createAccount: create,
      );
      if (!mounted) return;
      setState(() => _status = 'Turn on sharing to pair with Chrome.');
    } catch (_) {
      if (mounted) {
        setState(() {
          _status = create
              ? 'Couldn’t create an account. Check your details.'
              : 'Couldn’t sign in. Check your details.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(),
      body: SpendForm(
        title: 'Chrome pairing',
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SpendNote(
                    'Share your budget summary and paused purchases. Your transaction history stays on this phone.',
                  ),
                  const SizedBox(height: 12),
                  if (!c.sync.isSignedIn) ...[
                    TextField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'Email'),
                    ),
                    const SizedBox(height: 8),
                    SpendPasswordField(controller: _passCtrl, enabled: !_busy),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          onPressed: _busy
                              ? null
                              : () => _signIn(create: false),
                          child: const Text('Sign in'),
                        ),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _signIn(create: true),
                          child: const Text('Create account'),
                        ),
                      ],
                    ),
                  ] else ...[
                    Text(
                      'Signed in as ${c.sync.currentEmail ?? c.sync.currentUid}',
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Share with Chrome'),
                      subtitle: Text(
                        c.sharingEnabled
                            ? 'Chrome can see your budget summary.'
                            : 'Chrome clears its saved balance when sharing stops.',
                      ),
                      value: c.sharingEnabled,
                      onChanged: (v) async {
                        await c.setSharingEnabled(v);
                        if (!mounted) return;
                        setState(() {
                          _status = c.lastSyncError == null
                              ? null
                              : 'Couldn’t update Chrome. Try syncing again.';
                        });
                      },
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: () async {
                            await c.maybeSyncBudgetSummary(force: true);
                            final summaryFailed = c.lastSyncError != null;
                            await c.pullSyncedPausedItemsFromChrome();
                            if (!mounted) return;
                            setState(() {
                              _status = summaryFailed || c.lastSyncError != null
                                  ? 'Couldn’t finish syncing. Try again.'
                                  : 'Synced with Chrome.';
                            });
                          },
                          child: const Text('Sync now'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            await c.signOutAndDisableSync();
                            setState(() => _status = 'Signed out.');
                          },
                          child: const Text('Sign out'),
                        ),
                      ],
                    ),
                  ],
                  if (_status != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _status!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
