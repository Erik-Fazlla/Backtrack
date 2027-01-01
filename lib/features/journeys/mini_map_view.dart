import 'package:flutter/material.dart';

import '../../services/mini_maps.dart';

/// A small drawn map of one journey: streets and paths, height lines, and
/// the trail on top.
class MiniMapView extends StatelessWidget {
  const MiniMapView({super.key, required this.map, required this.color});
  final Future<MiniMap> map;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FutureBuilder<MiniMap>(
      future: map,
      builder: (_, s) => RepaintBoundary(
        child: ColoredBox(
          color: dark ? const Color(0xFF14251C) : const Color(0xFFE3EEDA),
          child: s.data == null
              ? const SizedBox.expand()
              : CustomPaint(
                  size: Size.infinite,
                  painter: _Painter(s.data!, color, dark: dark),
                ),
        ),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter(this.map, this.color, {required this.dark});
  final MiniMap map;
  final Color color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final side = size.longestSide;
    final dx = (size.width - side) / 2, dy = (size.height - side) / 2;
    Path path(List<MiniLine> lines) {
      final p = Path();
      for (final l in lines) {
        p.moveTo(dx + l.first.$1 * side, dy + l.first.$2 * side);
        for (final (x, y) in l.skip(1)) {
          p.lineTo(dx + x * side, dy + y * side);
        }
      }
      return p;
    }

    Paint pen(Color c, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = c
      ..strokeWidth = width;

    final line = dark ? const Color(0xFF6C8277) : const Color(0xFFB98253);
    canvas
      ..drawPath(path(map.streets),
          pen(dark ? const Color(0xFF33473C) : Colors.white, 1.2))
      ..drawPath(path(map.hills), pen(line, 0.6))
      ..drawPath(path(map.bigHills), pen(line, 1.3));
    final trail = path(map.trail);
    final hsl = HSLColor.fromColor(color);
    canvas
      ..drawPath(trail, pen(dark ? const Color(0xFF04100A) : Colors.white, 6.5))
      ..drawPath(
          trail,
          pen(
              // Dark category colours must still be seen on black.
              dark && hsl.lightness < 0.5
                  ? hsl.withLightness(0.5).toColor()
                  : color,
              3.6));
  }

  @override
  bool shouldRepaint(_Painter old) =>
      old.map != map || old.color != color || old.dark != dark;
}
