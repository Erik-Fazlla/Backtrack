import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Backtrack-orange light cone from the "you are here" dot, pointing where
/// the phone faces. Drawn pointing north; the map turns it to the heading.
void paintHeadingBeam(Canvas canvas, Size size, double widthDeg) {
  const color = Color(0xFFFF6B00);
  final c = size.center(Offset.zero);
  final r = size.width / 2;
  final half = widthDeg / 2 * math.pi / 180;
  final path = Path()
    ..moveTo(c.dx, c.dy)
    ..arcTo(Rect.fromCircle(center: c, radius: r), -math.pi / 2 - half,
        half * 2, false)
    ..close();
  final paint = Paint()
    ..shader = RadialGradient(
      colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0)],
    ).createShader(Rect.fromCircle(center: c, radius: r));
  canvas.drawPath(path, paint);
}
