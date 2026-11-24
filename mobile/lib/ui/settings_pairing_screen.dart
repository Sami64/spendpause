import 'package:material_ui/material_ui.dart';

import '../data/native_ai_bridge.dart';
import '../data/spendpause_controller.dart';

class SettingsPairingScreen extends StatefulWidget {
  const SettingsPairingScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<SettingsPairingScreen> createState() => _SettingsPairingScreenState();
}

class _SettingsPairingScreenState extends State<SettingsPairingScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _inboxEmailCtrl = TextEditingController();

  NativeAiDiagnostics? _diagnostics;
  String? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _inboxEmailCtrl.text = widget.controller.connectedEmailAddress ?? '';
    _loadDiagnostics();
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _inboxEmailCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDiagnostics() async {
    final diag = await widget.controller.ai.getDiagnostics();
    if (mounted) setState(() => _diagnostics = diag);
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
      setState(() => _status = 'Signed in. Enable summary sharing below to pair Chrome.');
    } catch (e) {
      setState(() => _status = 'Auth error: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Pairing, Sync & Privacy')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Chrome Extension Pairing (Firebase Auth + Firestore)',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Only your opt-in budget summary and paused-item statuses sync to Firestore under owner-only rules. Individual accounts and your full transaction ledger stay on this phone.',
                  ),
                  const SizedBox(height: 12),
                  if (!c.sync.isSignedIn) ...[
                    TextField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _passCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Password',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          onPressed: _busy ? null : () => _signIn(create: false),
                          child: const Text('Sign in'),
                        ),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _signIn(create: true),
                          child: const Text('Create account'),
                        ),
                      ],
                    ),
                  ] else ...[
                    Text('Signed in as: ${c.sync.currentEmail ?? c.sync.currentUid}'),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Share opt-in budget summary with Chrome'),
                      subtitle: Text(
                        c.sharingEnabled
                            ? 'Active (Revision #${c.syncRevision})'
                            : 'Revoked / Off — Chrome clears cached balance.',
                      ),
                      value: c.sharingEnabled,
                      onChanged: (v) async {
                        await c.setSharingEnabled(v);
                        setState(() {});
                      },
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: () async {
                            await c.maybeSyncBudgetSummary(force: true);
                            await c.pullSyncedPausedItemsFromChrome();
                            setState(() => _status = 'Synced with Firestore.');
                          },
                          child: const Text('Sync now'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            await c.signOutAndDisableSync();
                            setState(() => _status = 'Signed out & sharing disabled.');
                          },
                          child: const Text('Sign out'),
                        ),
                      ],
                    ),
                  ],
                  if (_status != null) ...[
                    const SizedBox(height: 8),
                    Text(_status!, style: TextStyle(color: Colors.teal.shade800)),
                  ],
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
                    'Optional Email Receipt Import',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Opt-in read-only receipt draft import (subject to Gmail restricted OAuth verification for production). Shared & pasted receipts always work without connecting email.',
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _inboxEmailCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Receipt inbox email (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      FilledButton.tonal(
                        onPressed: () async {
                          await c.setEmailImportConnection(
                            connected: true,
                            emailAddress: _inboxEmailCtrl.text.trim(),
                          );
                          setState(() {});
                        },
                        child: Text(
                          c.emailImportConnected ? 'Connected' : 'Enable draft queue',
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (c.emailImportConnected)
                        OutlinedButton(
                          onPressed: () async {
                            await c.setEmailImportConnection(connected: false);
                            setState(() {});
                          },
                          child: const Text('Disconnect'),
                        ),
                    ],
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
                    'Hybrid AI Runtime Diagnostics',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  if (_diagnostics == null)
                    const Text('Checking native adapter…')
                  else ...[
                    Text('Platform: ${_diagnostics!.platform}'),
                    Text('Local model ready: ${_diagnostics!.localModelAvailable}'),
                    Text('Details: ${_diagnostics!.localModelDescription}'),
                    Text('App Check installed: ${_diagnostics!.appCheckReady}'),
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
