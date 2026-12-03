import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Original MDOB INDUSTRY mark: a rounded tile with a stylised "M" whose middle
/// stroke ends in a signal dot with two arcs (a remote link).
class MdobLogo extends StatelessWidget {
  const MdobLogo({super.key, this.size = 48});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: size, child: CustomPaint(painter: _LogoPainter()));
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final r = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(s.width * 0.28));
    canvas.drawRRect(
      r,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MdobColors.blue, Color(0xFF1B3FB8)],
        ).createShader(Offset.zero & s),
    );
    final w = s.width;
    final stroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.09
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final m = Path()
      ..moveTo(w * 0.24, w * 0.72)
      ..lineTo(w * 0.24, w * 0.30)
      ..lineTo(w * 0.47, w * 0.56)
      ..lineTo(w * 0.70, w * 0.30)
      ..lineTo(w * 0.70, w * 0.50);
    canvas.drawPath(m, stroke);
    final dot = Offset(w * 0.70, w * 0.70);
    canvas.drawCircle(dot, w * 0.065, Paint()..color = MdobColors.teal);
    final arc = Paint()
      ..color = MdobColors.teal
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.045
      ..strokeCap = StrokeCap.round;
    for (final rad in [0.13, 0.21]) {
      canvas.drawArc(Rect.fromCircle(center: dot, radius: w * rad), -pi * 0.15, pi * 0.55, false, arc);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class MdobWordmark extends StatelessWidget {
  const MdobWordmark({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      MdobLogo(size: compact ? 32 : 44),
      const SizedBox(width: 12),
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('MDOB Remote Access', style: (compact ? t.titleMedium : t.titleLarge)?.copyWith(fontWeight: FontWeight.w800)),
        Text('by MDOB INDUSTRY',
            style: t.labelSmall?.copyWith(letterSpacing: 1.4, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    ]);
  }
}
