import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/ai_model_config.dart';
import '../data/purchase_coach.dart';
import '../domain/money.dart';
import 'spend_style.dart';

class PurchaseCoachScreen extends StatefulWidget {
  const PurchaseCoachScreen({
    super.key,
    required this.facts,
    this.cloudAnswer = streamPurchaseCoach,
  });

  final PurchaseCoachFacts facts;
  final Stream<PurchaseCoachEvent> Function({
    required String question,
    required String modelName,
    required PurchaseCoachFacts facts,
    required List<CoachExchange> history,
  })
  cloudAnswer;

  @override
  State<PurchaseCoachScreen> createState() => _PurchaseCoachScreenState();
}

class _CoachTurn {
  _CoachTurn(this.question);

  final String question;
  final tools = <CoachTool>{};
  String answer = '';
  String? model;
  bool cloud = false;
  bool failed = false;
}

class _PurchaseCoachScreenState extends State<PurchaseCoachScreen> {
  final _question = TextEditingController();
  final _scroll = ScrollController();
  final _turns = <_CoachTurn>[];
  StreamSubscription<PurchaseCoachEvent>? _subscription;
  bool _loading = false;
  bool _allowCloud = false;

  List<CoachExchange> get _history => [
    for (final turn in _turns)
      if (turn.answer.isNotEmpty && !turn.failed)
        (question: turn.question, answer: turn.answer),
  ];

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _question.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _ask([String? suggestion]) async {
    final question = (suggestion ?? _question.text).trim();
    if (_loading || question.isEmpty || question.length > 300) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final history = _history;
    final turn = _CoachTurn(question);
    setState(() {
      _question.clear();
      _turns.add(turn);
      _loading = true;
    });
    _scrollToLatest();

    LocalCoachAnswer? result;
    try {
      result = await askLocalPurchaseCoach(
        question: question,
        facts: widget.facts,
        history: history,
      );
    } on Exception catch (error) {
      debugPrint('On-device purchase coach failed (${error.runtimeType}).');
    }
    if (!mounted) return;
    if (result == null && _allowCloud) {
      _askCloud(turn);
      return;
    }
    setState(() {
      _loading = false;
      turn.model = result?.modelName;
      turn.answer = result?.text ?? '';
      turn.failed = result == null;
    });
    _scrollToLatest();
  }

  Future<void> _enableCloud({_CoachTurn? retry}) async {
    if (_loading) return;
    if (!_allowCloud) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Allow cloud fallback for this chat?'),
          content: const Text(
            'SpendPause tries on-device AI first. If it can’t answer, Gemini '
            'receives your question, recent messages, and the budget totals '
            'it requests. Approval ends when you leave this chat.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Allow for this chat'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
      setState(() => _allowCloud = true);
    }
    if (retry != null) _askCloud(retry);
  }

  void _askCloud(_CoachTurn turn) {
    final model = AiModelConfig.model(AiModelConfig.coachKey);
    final history = _history;
    setState(() {
      _loading = true;
      turn.cloud = true;
      turn.failed = false;
      turn.answer = '';
      turn.model = null;
      turn.tools.clear();
    });
    _subscription = widget
        .cloudAnswer(
          question: turn.question,
          modelName: model,
          facts: widget.facts,
          history: history,
        )
        .listen(
          (event) {
            if (!mounted) return;
            final followTail =
                !_scroll.hasClients || _scroll.position.extentAfter < 72;
            setState(() {
              if (event.tool case final tool?) turn.tools.add(tool);
              if (event.text case final text?) {
                turn.model = model;
                turn.answer += text;
              }
            });
            if (followTail) _scrollToLatest();
          },
          onError: (Object error) {
            debugPrint('Purchase coach failed (${error.runtimeType}).');
            if (!mounted) return;
            setState(() {
              _loading = false;
              turn.answer = '';
              turn.failed = true;
            });
            _scrollToLatest();
          },
          onDone: () {
            if (mounted) setState(() => _loading = false);
          },
          cancelOnError: true,
        );
  }

  @override
  Widget build(BuildContext context) {
    final facts = widget.facts;
    final amount = Money.format(facts.amountMinor, currency: facts.currency);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Ask before you buy')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: SpendNote(
                      facts.isEstimate
                          ? 'Estimated purchase · $amount'
                          : 'Purchase · $amount',
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _loading
                        ? null
                        : () {
                            if (_allowCloud) {
                              setState(() => _allowCloud = false);
                            } else {
                              unawaited(_enableCloud());
                            }
                          },
                    icon: Icon(
                      _allowCloud ? Icons.cloud_outlined : Icons.phonelink_lock,
                    ),
                    label: Text(
                      _allowCloud ? 'Cloud fallback on' : 'On-device only',
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(20),
                children: [
                  if (_turns.isEmpty) ...[
                    Text(
                      'What would you like to check?',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final prompt in [
                          'Can I still cover my bills this week?',
                          'What changes if I skip this purchase?',
                        ])
                          ActionChip(
                            label: Text(prompt),
                            onPressed: () => _ask(prompt),
                          ),
                      ],
                    ),
                  ],
                  for (final turn in _turns)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: _CoachMessage(
                        turn: turn,
                        loading: identical(turn, _turns.last) && _loading,
                        retry:
                            identical(turn, _turns.last) &&
                                turn.failed &&
                                !_loading
                            ? () => _enableCloud(retry: turn)
                            : null,
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _question,
                      enabled: !_loading,
                      maxLength: 300,
                      maxLines: 3,
                      minLines: 1,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: _turns.isEmpty
                            ? 'Ask about this purchase'
                            : 'Ask a follow-up',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Send question',
                    onPressed: _loading || _question.text.trim().isEmpty
                        ? null
                        : () => _ask(),
                    icon: const Icon(Icons.arrow_upward_rounded),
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

class _CoachMessage extends StatelessWidget {
  const _CoachMessage({
    required this.turn,
    required this.loading,
    required this.retry,
  });

  final _CoachTurn turn;
  final bool loading;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              turn.question,
              style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                if (turn.model case final model?)
                  SpendNote(
                    turn.cloud ? 'Cloud AI · $model' : 'On-device AI · $model',
                  )
                else if (loading)
                  SpendNote(
                    turn.cloud
                        ? 'Asking cloud Gemini…'
                        : 'Trying on-device AI…',
                  ),
                if (turn.tools.isNotEmpty)
                  Text(
                    turn.tools.map((tool) => tool.label).join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                if (loading && turn.answer.isEmpty)
                  const LinearProgressIndicator(),
                if (turn.answer.isNotEmpty) SelectableText(turn.answer),
                if (turn.failed)
                  Text(
                    turn.cloud
                        ? 'Cloud AI couldn’t finish the answer.'
                        : 'On-device AI couldn’t answer this question.',
                  ),
                if (retry != null)
                  OutlinedButton.icon(
                    onPressed: retry,
                    icon: const Icon(Icons.cloud_outlined),
                    label: const Text('Retry with cloud AI'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
