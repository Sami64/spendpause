import 'package:material_ui/material_ui.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import 'spend_style.dart';

class SpendAppearancePicker extends StatelessWidget {
  const SpendAppearancePicker({super.key, required this.controller});

  final SpendPauseController controller;

  Future<void> _pick(BuildContext context) async {
    final appearance = await showSpendOptions<SpendAppearance>(
      context,
      title: 'Choose appearance',
      options: [
        for (final appearance in SpendAppearance.values)
          (
            value: appearance,
            label: appearance.label,
            icon: appearance == controller.appearance
                ? Icons.check_rounded
                : appearance.icon,
          ),
      ],
    );
    if (appearance == null || !context.mounted) return;
    try {
      await controller.setAppearance(appearance);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save appearance. Try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SpendActionRow(
      'Appearance',
      Icons.contrast_rounded,
      detail: controller.appearance.label,
      onTap: () => _pick(context),
    ),
  );
}

extension SpendAppearancePresentation on SpendAppearance {
  String get label => switch (this) {
    SpendAppearance.system => 'System',
    SpendAppearance.light => 'Light',
    SpendAppearance.dark => 'Dark',
  };

  IconData get icon => switch (this) {
    SpendAppearance.system => Icons.settings_brightness,
    SpendAppearance.light => Icons.light_mode_outlined,
    SpendAppearance.dark => Icons.dark_mode_outlined,
  };
}
