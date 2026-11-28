import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import 'spend_mark.dart';

class SpendLaunch extends StatefulWidget {
  const SpendLaunch({super.key, required this.load, required this.ready});

  final Future<SpendPauseController> Function() load;
  final Widget Function(SpendPauseController) ready;

  @override
  State<SpendLaunch> createState() => _SpendLaunchState();
}

class _SpendLaunchState extends State<SpendLaunch>
    with SingleTickerProviderStateMixin {
  static const _nativeLaunch = MethodChannel('com.spendpause.app/launch');

  late Future<SpendPauseController> _startup = widget.load();
  bool _introScheduled = false;
  late final _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  );
  late final _settle = TweenSequence<double>([
    TweenSequenceItem(
      weight: 55,
      tween: Tween(
        begin: 1.0,
        end: 1.24,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
    ),
    TweenSequenceItem(
      weight: 45,
      tween: Tween(
        begin: 1.24,
        end: 1.16,
      ).chain(CurveTween(curve: Curves.easeInOutCubic)),
    ),
  ]).animate(_intro);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else if (!_introScheduled && _intro.isDismissed) {
      _introScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startIntro();
      });
    }
  }

  Future<void> _startIntro() async {
    if (Theme.of(context).platform == TargetPlatform.android) {
      try {
        await _nativeLaunch
            .invokeMethod<void>('waitForSystemSplash')
            .timeout(const Duration(milliseconds: 400));
      } on Exception {
        // Android can resume without a system splash.
      }
    }
    if (mounted && _intro.isDismissed) _intro.forward();
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return FutureBuilder<SpendPauseController>(
      future: _startup,
      builder: (context, snapshot) => AnimatedBuilder(
        animation: _intro,
        builder: (context, splash) {
          final controller = snapshot.data;
          final ready =
              controller != null && (reducedMotion || _intro.isCompleted);
          return AnimatedSwitcher(
            duration: reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 230),
            switchInCurve: Curves.easeOutCubic,
            child: ready
                ? KeyedSubtree(
                    key: const ValueKey('app-ready'),
                    child: widget.ready(controller),
                  )
                : snapshot.hasError
                ? Scaffold(
                    key: const ValueKey('startup-error'),
                    body: SafeArea(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Couldn’t open your transactions.'),
                              const SizedBox(height: 16),
                              FilledButton(
                                onPressed: () =>
                                    setState(() => _startup = widget.load()),
                                child: const Text('Try again'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : splash,
          );
        },
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          key: const ValueKey('brand-splash'),
          value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          child: ColoredBox(
            color: theme.scaffoldBackgroundColor,
            child: SizedBox.expand(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (!reducedMotion)
                    AnimatedBuilder(
                      animation: _intro,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: theme.colorScheme.primary),
                        ),
                        child: const SizedBox.square(dimension: 116),
                      ),
                      builder: (context, ring) {
                        final time = _intro.value;
                        final opacity = time < .26
                            ? time / .26
                            : (1 - time) / .74;
                        return Opacity(
                          opacity: opacity * .48,
                          child: Transform.scale(
                            scale: .52 + time * .62,
                            child: ring,
                          ),
                        );
                      },
                    ),
                  ScaleTransition(
                    key: const ValueKey('launch-mark-motion'),
                    scale: _settle,
                    child: const SpendMark(width: 66),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
