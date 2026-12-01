import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';

/// The MacroTime plate and clock. The same mark is used on the app icon.
class MacroTimeMark extends StatelessWidget {
  const MacroTimeMark({super.key, this.reveal});

  final Animation<double>? reveal;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          painter: _PlateClock(reveal),
          child: const SizedBox.expand(),
        ),
      );
}

class _PlateClock extends CustomPainter {
  _PlateClock(this.reveal) : super(repaint: reveal);

  final Animation<double>? reveal;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 240);
    const center = Offset(120, 120);
    final progress = reveal?.value ?? 1;
    final settled = Curves.easeOutCubic.transform(progress);
    final paint = Paint()..isAntiAlias = true;
    for (final radius in [106.0, 117.0]) {
      canvas.drawCircle(
        center,
        radius,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = AppColors.ivory.withValues(alpha: .14),
      );
    }
    const segments = [
      (-2.70, 2.25, AppColors.gold),
      (-.29, 1.27, AppColors.coral),
      (1.14, 2.27, Color(0xFFACC6A6)),
    ];
    for (final (start, sweep, color) in segments) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 93),
        start,
        sweep * settled,
        false,
        paint
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 9
          ..color = color,
      );
    }
    paint.style = PaintingStyle.fill;
    canvas.drawCircle(
      center.translate(0, 5),
      75,
      paint..color = AppColors.charcoal.withValues(alpha: .28),
    );
    canvas.drawCircle(center, 74, paint..color = AppColors.ivory);
    canvas.drawCircle(
      center,
      59,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..color = AppColors.pine.withValues(alpha: .22),
    );
    for (var index = 0; index < 4; index++) {
      final angle = math.pi * index / 2;
      canvas.drawCircle(
        center.translate(51 * math.cos(angle), 51 * math.sin(angle)),
        2.5,
        paint
          ..style = PaintingStyle.fill
          ..color = AppColors.sage,
      );
    }
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-.68 + (1 - settled) * 1.85);
    paint
      ..color = AppColors.pine
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 5
      ..style = PaintingStyle.stroke;
    canvas.drawLine(const Offset(0, 5), const Offset(0, -24), paint);
    final tines = Path()
      ..moveTo(-9, -43)
      ..lineTo(-9, -33)
      ..quadraticBezierTo(-9, -26, 0, -26)
      ..quadraticBezierTo(9, -26, 9, -33)
      ..lineTo(9, -43)
      ..moveTo(0, -43)
      ..lineTo(0, -26);
    canvas.drawPath(tines, paint);
    canvas.restore();
    canvas.drawLine(
      center,
      const Offset(147, 132),
      paint
        ..strokeWidth = 5.5
        ..color = AppColors.pine,
    );
    canvas.drawCircle(
      center,
      6.5,
      paint
        ..style = PaintingStyle.fill
        ..color = AppColors.gold,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlateClock oldDelegate) => reveal != oldDelegate.reveal;
}
