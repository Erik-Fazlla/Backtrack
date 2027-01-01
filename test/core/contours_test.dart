import 'dart:math' as math;
import 'dart:typed_data';

import 'package:backtrack/core/contours.dart';
import 'package:flutter_test/flutter_test.dart';

Float32List _grid(int side, double Function(int x, int y) h) =>
    Float32List.fromList([
      for (var y = 0; y < side; y++)
        for (var x = 0; x < side; x++) h(x, y),
    ]);

void main() {
  test('an even slope: straight lines, at the right place', () {
    final lines = contours(_grid(11, (x, _) => 100.0 + x * 5), 11, 20);
    expect({for (final l in lines) l.height}, {120, 140});
    final l = lines.firstWhere((l) => l.height == 120);
    expect(l.xy, hasLength(4), reason: 'points in between are left out');
    expect([l.xy[0], l.xy[2]], [4, 4]);
    expect({l.xy[1], l.xy[3]}, {0, 10});
  });

  test('a round hill: one closed ring for each height', () {
    final h = _grid(41, (x, y) => 105.0 - 3 * math.sqrt(
        math.pow(x - 20, 2) + math.pow(y - 20, 2)));
    final lines =
        contours(h, 41, 20).where((l) => l.height == 60 || l.height == 80);
    expect([for (final l in lines) l.height]..sort(), [60, 80]);
    final ring = lines.firstWhere((l) => l.height == 60);
    expect([ring.xy[0], ring.xy[1]],
        [ring.xy[ring.xy.length - 2], ring.xy.last]);
    for (var i = 0; i < ring.xy.length; i += 2) {
      final r = math.sqrt(
          math.pow(ring.xy[i] - 20, 2) + math.pow(ring.xy[i + 1] - 20, 2));
      expect(r, closeTo(15, 0.2));
    }
  });

  test('no line where there is no data, flat ground has none', () {
    expect(contours(_grid(8, (_, _) => 42), 8, 20), isEmpty);
    final h = _grid(8, (x, _) => x > 3 ? double.nan : x * 10.0);
    for (final l in contours(h, 8, 20)) {
      for (var i = 0; i < l.xy.length; i += 2) {
        expect(l.xy[i], lessThanOrEqualTo(3));
      }
    }
  });

  test('a saddle keeps two separate lines', () {
    final h = Float32List.fromList([30, 10, 10, 30]);
    final lines = contours(h, 2, 20);
    expect(lines, hasLength(2));
  });
}
