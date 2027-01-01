import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A ring of marks around the arrow that shows where to turn.
/// Straight up is where you are facing.
class DirectionDial extends StatelessWidget {
  const DirectionDial({super.key, required this.child});
  final Widget child;

  static const size = 100.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _Marks(cs.onSurface, cs.onSurfaceVariant),
        child: Center(child: child),
      ),
    );
  }
}

class _Marks extends CustomPainter {
  _Marks(this.strong, this.faint);
  final Color strong, faint;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2;
    for (var i = 0; i < 48; i++) {
      final main = i % 12 == 0;
      final a = i * math.pi / 24;
      final way = Offset(math.sin(a), -math.cos(a));
      canvas.drawLine(
        c + way * (r - 1.5),
        c + way * (r - (main ? 10 : 6)),
        Paint()
          ..color = main ? strong : faint.withValues(alpha: 0.6)
          ..strokeWidth = main ? 2.5 : 1.3
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_Marks old) =>
      old.strong != strong || old.faint != faint;
}
