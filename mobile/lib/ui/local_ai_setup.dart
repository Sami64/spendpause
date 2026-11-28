import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/native_ai_bridge.dart';
import 'spend_style.dart';

class LocalAiSetup extends StatefulWidget {
  const LocalAiSetup({super.key, required this.ai, this.onContinue});

  final SpendPauseAiGateway ai;
  final VoidCallback? onContinue;

  @override
  State<LocalAiSetup> createState() => _LocalAiSetupState();
}

class _LocalAiSetupState extends State<LocalAiSetup> {
  NativeAiDiagnostics? _diagnostics;
  Timer? _poll;
  int _check = 0;
  bool _checking = true;
  bool _downloadRequested = false;
  bool _downloadFailed = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    _poll?.cancel();
    final check = ++_check;
    final diagnostics = await widget.ai.getDiagnostics();
    if (!mounted || check != _check) return;
    setState(() {
      _diagnostics = diagnostics;
      _checking = false;
      if (diagnostics.status == LocalModelStatus.ready) _downloadFailed = false;
    });
    if (_downloadRequested ||
        diagnostics.status == LocalModelStatus.downloading) {
      _poll = Timer(const Duration(seconds: 2), _refresh);
    }
  }

  void _checkAgain() {
    setState(() {
      _checking = true;
      _downloadFailed = false;
    });
    _refresh();
  }

  Future<void> _download() async {
    if (_downloadRequested) return;
    setState(() {
      _downloadRequested = true;
      _downloadFailed = false;
    });
    _poll = Timer(const Duration(seconds: 1), _refresh);
    try {
      await widget.ai.downloadLocalModel();
    } catch (_) {
      if (mounted) setState(() => _downloadFailed = true);
    } finally {
      if (mounted) {
        setState(() => _downloadRequested = false);
        await _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _downloadRequested
        ? LocalModelStatus.downloading
        : _diagnostics?.status ?? LocalModelStatus.unknown;
    final progress = _diagnostics?.downloadProgress;
    final ready = status == LocalModelStatus.ready;
    final downloading = status == LocalModelStatus.downloading;
    final canDownload = status == LocalModelStatus.downloadable;
    final canRetry =
        status != LocalModelStatus.ready && !downloading && !canDownload;
    final entirelyOptional = !_checking && !canDownload && !downloading;
    final (title, detail) = _checking
        ? ('Checking this phone…', 'Looking for on-device AI.')
        : switch (status) {
            LocalModelStatus.ready => (
              'Ready to use',
              'Read receipts and check purchases with AI on this phone.',
            ),
            LocalModelStatus.downloadable => (
              'Ready to download',
              'Get the model for AI that runs on this phone.',
            ),
            LocalModelStatus.downloading => (
              'Downloading…',
              widget.onContinue == null
                  ? 'Keep SpendPause open while it downloads.'
                  : 'You can continue setup while it downloads.',
            ),
            LocalModelStatus.unavailable => (
              'Unavailable on this phone',
              'You can still scan receipts and enter purchases.',
            ),
            LocalModelStatus.systemManaged => (
              'Managed by iOS',
              'If supported, turn on Apple Intelligence in your phone’s settings.',
            ),
            LocalModelStatus.unknown => (
              'Couldn’t check this phone',
              'You can check again here anytime.',
            ),
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: theme.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Icon(
                  ready ? Icons.check_circle_outline : Icons.memory_rounded,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
                Semantics(
                  liveRegion: true,
                  child: Text(title, style: theme.textTheme.titleLarge),
                ),
                SpendNote(detail),
                if (_checking || downloading)
                  LinearProgressIndicator(
                    value: downloading
                        ? progress?.clamp(0.0, 1.0).toDouble()
                        : null,
                    semanticsLabel: downloading
                        ? 'Model download'
                        : 'Checking availability',
                  ),
              ],
            ),
          ),
        ),
        if (_downloadFailed) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              'The download didn’t finish. Try again.',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (!_checking && canDownload)
          FilledButton.icon(
            onPressed: _download,
            icon: const Icon(Icons.download_rounded),
            label: Text(_downloadFailed ? 'Retry download' : 'Download model'),
          ),
        if (widget.onContinue case final next?)
          if (entirelyOptional)
            FilledButton(
              key: const Key('onboarding_ai_continue'),
              onPressed: next,
              child: const Text('Continue'),
            )
          else
            TextButton(
              key: const Key('onboarding_ai_continue'),
              onPressed: next,
              child: Text(downloading ? 'Continue for now' : 'Do this later'),
            ),
        if (canRetry && !_checking)
          TextButton(onPressed: _checkAgain, child: const Text('Check again')),
        if (widget.onContinue == null)
          if (_diagnostics case final diagnostics?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SpendNote(
                diagnostics.appCheckReady
                    ? 'App Check configured'
                    : 'App Check unavailable',
              ),
            ),
      ],
    );
  }
}
