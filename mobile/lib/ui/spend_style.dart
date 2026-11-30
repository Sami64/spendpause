import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const spendInk = Color(0xFF0A2228);
const spendGreen = Color(0xFF087746);
const spendPaper = Color(0xFFF5F4EF);
const spendNight = Color(0xFF0B1410);
const spendCard = Color(0xFF0C4935);
const spendMint = Color(0xFFDDF4E8);
const spendPagePadding = EdgeInsets.fromLTRB(20, 12, 20, 32);
const spendShowFixtures = bool.fromEnvironment('SPENDPAUSE_SHOW_FIXTURES');

ThemeData spendTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final tint = dark ? const Color(0xFF6EE7B7) : spendGreen;
  final background = dark ? spendNight : spendPaper;
  final surface = dark ? const Color(0xFF13201A) : const Color(0xFFFFFEFC);
  final ink = dark ? const Color(0xFFECFDF5) : spendInk;
  final secondary = dark ? const Color(0xFF94A89E) : const Color(0xFF50615B);
  final line = dark
      ? const Color.fromRGBO(167, 243, 208, 0.12)
      : const Color(0xFFDDE4DD);
  final tintSurface = dark ? const Color(0xFF1A2C24) : const Color(0xFFE4F0E8);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: spendGreen,
        brightness: brightness,
      ).copyWith(
        primary: tint,
        onPrimary: dark ? const Color(0xFF07150F) : Colors.white,
        primaryContainer: tintSurface,
        onPrimaryContainer: tint,
        secondary: tint,
        secondaryContainer: tintSurface,
        onSecondaryContainer: tint,
        surface: surface,
        surfaceContainerLow: background,
        surfaceContainerHigh: dark
            ? const Color(0xFF1A2C24)
            : const Color(0xFFEDF0E9),
        onSurface: ink,
        onSurfaceVariant: secondary,
        outline: dark ? const Color(0xFF6A8378) : const Color(0xFF7E8D84),
        outlineVariant: line,
      );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final text = base.textTheme.apply(bodyColor: ink, displayColor: ink);
  final inputShape = BorderRadius.circular(14);
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  );
  return base.copyWith(
    scaffoldBackgroundColor: background,
    textTheme: text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.9,
        height: 1.12,
      ),
      headlineSmall: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
      titleLarge: text.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: text.bodyLarge?.copyWith(height: 1.35),
      bodyMedium: text.bodyMedium?.copyWith(height: 1.35),
      labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 20,
      titleTextStyle: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: OutlineInputBorder(borderRadius: inputShape),
      enabledBorder: OutlineInputBorder(
        borderRadius: inputShape,
        borderSide: BorderSide(color: line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: inputShape,
        borderSide: BorderSide(color: tint, width: 2),
      ),
      labelStyle: TextStyle(color: secondary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: buttonShape,
        side: BorderSide(color: scheme.outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: buttonShape,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 65,
      backgroundColor: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      indicatorColor: tintSurface,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelSmall?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? tint : secondary,
        ),
      ),
    ),
  );
}

class SpendPasswordField extends StatefulWidget {
  const SpendPasswordField({
    super.key,
    required this.controller,
    this.enabled = true,
    this.autofillHints,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool enabled;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onSubmitted;

  @override
  State<SpendPasswordField> createState() => _SpendPasswordFieldState();
}

class _SpendPasswordFieldState extends State<SpendPasswordField> {
  bool _visible = false;

  @override
  void didUpdateWidget(SpendPasswordField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _visible = false;
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    enabled: widget.enabled,
    autofillHints: widget.autofillHints,
    keyboardType: TextInputType.visiblePassword,
    autocorrect: false,
    enableSuggestions: false,
    obscureText: !_visible,
    onSubmitted: widget.onSubmitted,
    decoration: InputDecoration(
      labelText: 'Password',
      suffixIcon: IconButton(
        tooltip: _visible ? 'Hide password' : 'Show password',
        onPressed: widget.enabled
            ? () => setState(() => _visible = !_visible)
            : null,
        icon: Icon(
          _visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        ),
      ),
    ),
  );
}

class SpendWordmark extends StatelessWidget {
  const SpendWordmark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return Semantics(
      label: 'SpendPause',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'assets/brand/mark${dark ? '_dark' : ''}.png',
            width: size * 1.55,
            height: size,
            gaplessPlayback: true,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Spend'),
                  TextSpan(
                    text: 'Pause',
                    style: TextStyle(color: scheme.primary),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: size * .83,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.7,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SpendPageTitle extends StatelessWidget {
  const SpendPageTitle(this.title, {super.key, this.description});

  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: theme.textTheme.headlineLarge),
        ),
        if (description != null) ...[
          const SizedBox(height: 6),
          Text(
            description!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 20),
      ],
    );
  }
}

class SpendForm extends StatelessWidget {
  const SpendForm({
    super.key,
    required this.children,
    this.title,
    this.description,
  });

  final List<Widget> children;
  final String? title;
  final String? description;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: spendPagePadding,
          children: [
            if (title case final title?)
              SpendPageTitle(title, description: description),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class SpendSectionLabel extends StatelessWidget {
  const SpendSectionLabel(this.label, {super.key, this.action});

  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(label, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        ?action,
      ],
    ),
  );
}

class SpendGroup extends StatelessWidget {
  const SpendGroup({super.key, required this.children, this.fields = false});

  final List<Widget> children;
  final bool fields;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i != 0) const Divider(indent: 16, endIndent: 16),
          children[i],
        ],
      ],
    );
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: fields
          ? Theme(
              data: theme.copyWith(
                inputDecorationTheme: theme.inputDecorationTheme.copyWith(
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(
                      color: theme.colorScheme.primary,
                      width: 2,
                    ),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 17,
                  ),
                ),
              ),
              child: content,
            )
          : content,
    );
  }
}

class SpendActionRow extends StatelessWidget {
  const SpendActionRow(
    this.label,
    this.icon, {
    super.key,
    this.onTap,
    this.detail,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      minTileHeight: 54,
      enabled: onTap != null,
      leading: Icon(
        icon,
        size: 21,
        color: onTap == null ? null : scheme.primary,
      ),
      title: Text(label),
      subtitle: detail == null ? null : Text(detail!),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: scheme.onSurfaceVariant,
        size: 20,
      ),
      onTap: onTap,
    );
  }
}

Future<T?> showSpendOptions<T>(
  BuildContext context, {
  required String title,
  String? detail,
  required List<({T value, String label, IconData icon})> options,
}) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 480),
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          if (detail != null) SpendNote(detail),
          const SizedBox(height: 8),
          for (final option in options)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(option.icon),
              title: Text(option.label),
              onTap: () => Navigator.pop(context, option.value),
            ),
        ],
      ),
    ),
  ),
);

class SpendNote extends StatelessWidget {
  const SpendNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class SpendSummary extends StatelessWidget {
  const SpendSummary({
    super.key,
    required this.label,
    required this.amount,
    this.detail,
    this.warning = false,
  });

  final String label;
  final String amount;
  final String? detail;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tint = warning ? scheme.onErrorContainer : scheme.onPrimaryContainer;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        color: warning ? scheme.errorContainer : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.titleSmall?.copyWith(color: tint)),
          const SizedBox(height: 4),
          SpendPageTransition(
            child: Text(
              amount,
              key: ValueKey(amount),
              style: theme.textTheme.headlineLarge?.copyWith(
                color: tint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (detail case final detail?) ...[
            const SizedBox(height: 8),
            Text(
              detail,
              style: theme.textTheme.bodyMedium?.copyWith(color: tint),
            ),
          ],
        ],
      ),
    );
  }
}

class SpendReveal extends StatelessWidget {
  const SpendReveal({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, progress, child) => Opacity(
        opacity: progress,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - progress)),
          child: child,
        ),
      ),
    );
  }
}

class SpendPageTransition extends StatelessWidget {
  const SpendPageTransition({
    super.key,
    required this.child,
    this.slide = false,
  });

  final Widget child;
  final bool slide;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      reverseDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 120),
      switchInCurve: Curves.easeOutCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topLeft,
        children: [
          for (final child in previous)
            IgnorePointer(
              child: ExcludeFocus(child: ExcludeSemantics(child: child)),
            ),
          ?current,
        ],
      ),
      transitionBuilder: (child, animation) {
        final visible = FadeTransition(opacity: animation, child: child);
        if (!slide || reduceMotion) return visible;
        return SlideTransition(
          position: Tween(
            begin: const Offset(0, .025),
            end: Offset.zero,
          ).animate(animation),
          child: visible,
        );
      },
      child: child,
    );
  }
}
