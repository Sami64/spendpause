import 'package:material_ui/material_ui.dart';

class SpendMark extends StatelessWidget {
  const SpendMark({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size(width, width * .65),
      painter: _SpendMarkPainter(
        Theme.of(context).brightness == Brightness.dark,
      ),
    ),
  );
}

class _SpendMarkPainter extends CustomPainter {
  const _SpendMarkPainter(this.dark);

  final bool dark;

  static final _wallet = Path.combine(
    PathOperation.difference,
    Path()
      ..addRRect(RRect.fromLTRBR(24, 38, 785, 550, const Radius.circular(141))),
    Path()..addOval(const Rect.fromLTRB(421, 102, 982, 663)),
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1000, size.height / 650);
    final paint = Paint();
    canvas.drawPath(
      _wallet,
      paint..color = dark ? const Color(0xFFDAEEE3) : const Color(0xFF0A2228),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(123, 162, 288, 205, const Radius.circular(21)),
      paint..color = dark ? const Color(0xFF0A2228) : const Color(0xFFEDF5EA),
    );
    canvas.drawOval(
      const Rect.fromLTRB(461, 142, 960, 641),
      paint..color = dark ? const Color(0xFF4CB87B) : const Color(0xFF087746),
    );
    paint.color = dark ? const Color(0xFF0A2228) : Colors.white;
    for (final x in [654.0, 735.0]) {
      canvas.drawRRect(
        RRect.fromLTRBR(x, 300, x + 38, 477, const Radius.circular(19)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpendMarkPainter oldDelegate) =>
      oldDelegate.dark != dark;
}
