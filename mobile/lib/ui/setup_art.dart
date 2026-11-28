import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'spend_mark.dart';
import 'spend_style.dart';

class SetupArt extends StatelessWidget {
  const SetupArt(this.step, {super.key});

  final int step;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: SpendReveal(
          child: SizedBox(
            width: step == 0 ? 188 : 98,
            height: step == 0 ? 134 : 69,
            child: CustomPaint(
              painter: _SetupArtPainter(step, scheme),
              child: step == 0
                  ? Center(
                      child: Transform.rotate(
                        angle: -.14,
                        child: const SpendMark(width: 106),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _SetupArtPainter extends CustomPainter {
  const _SetupArtPainter(this.step, this.scheme);

  final int step;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 188, size.height / 134);
    final mint = Paint()..color = scheme.primaryContainer;
    final green = Paint()..color = scheme.primary;
    final gold = Paint()..color = const Color(0xFFECCB76);
    final paper = Paint()..color = scheme.surface;
    canvas.save();
    canvas.translate(87, 69);
    canvas.rotate(-.13);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-65, -44, 130, 88),
        const Radius.circular(34),
      ),
      mint,
    );
    canvas.restore();

    if (step == 0) {
      final orbit = Paint()
        ..color = scheme.primary.withValues(alpha: .48)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        const Rect.fromLTWH(23, 27, 139, 82),
        -.55,
        1.2,
        false,
        orbit,
      );
      canvas.drawCircle(const Offset(154, 36), 8, gold);
      canvas.drawCircle(const Offset(36, 100), 4, green);
      final gleam = Path()
        ..moveTo(171, 64)
        ..lineTo(171, 78)
        ..moveTo(164, 71)
        ..lineTo(178, 71);
      canvas.drawPath(gleam, orbit);
    } else {
      canvas.save();
      canvas.translate(81, 67);
      canvas.rotate(-.24);
      canvas.drawRRect(
        RRect.fromLTRBR(-35, -22, 37, 22, const Radius.circular(12)),
        green,
      );
      canvas.drawRRect(
        RRect.fromLTRBR(-24, -11, -9, -7, const Radius.circular(2)),
        paper,
      );
      canvas.restore();
      canvas.drawCircle(const Offset(119, 82), 19, gold);
      canvas.drawArc(
        const Rect.fromLTWH(106, 69, 26, 26),
        -math.pi / 2,
        5.4,
        false,
        Paint()
          ..color = const Color(0xFF85652B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SetupArtPainter oldDelegate) =>
      oldDelegate.step != step || oldDelegate.scheme != scheme;
}
