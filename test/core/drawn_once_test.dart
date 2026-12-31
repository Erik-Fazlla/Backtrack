import 'dart:math' as math;

import 'package:backtrack/core/drawn_once.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/route.dart';
import 'package:flutter_test/flutter_test.dart';

/// [x] metres east and [y] north of a point in the hills.
TrackPoint at(double x, double y) => TrackPoint(
  lat: 38 + y / 111195,
  lon: 23 + x / (111195 * math.cos(38 * math.pi / 180)),
  accuracyM: 3,
  time: DateTime.utc(2027),
);

/// Points every 8 m from corner to corner.
List<TrackPoint> walk(List<(double, double)> corners) {
  final out = [at(corners.first.$1, corners.first.$2)];
  for (var i = 1; i < corners.length; i++) {
    final (ax, ay) = corners[i - 1];
    final (bx, by) = corners[i];
    final n = (math.sqrt(math.pow(bx - ax, 2) + math.pow(by - ay, 2)) / 8)
        .ceil();
    for (var k = 1; k <= n; k++) {
      out.add(at(ax + (bx - ax) * k / n, ay + (by - ay) * k / n));
    }
  }
  return out;
}

double metres(Iterable<DrawnLine> l) =>
    l.fold(0.0, (d, x) => d + trailDistance(x.points));

void main() {
  test('one way out: exactly as recorded', () {
    final pts = walk([(0, 0), (0, 200), (150, 260)]);
    final l = drawnOnce(pts, RouteLeg.single).single;
    expect(l.points, pts);
    expect(l.back, isFalse);
  });

  test('back the same way with the GPS 10 m off: one line', () {
    final out = walk([(0, 0), (0, 300)]);
    final pts = [
      ...out,
      ...walk([(10, 296), (10, 0)]),
    ];
    final l = drawnOnce(pts, [
      const RouteLeg(0, back: false),
      RouteLeg(out.length, back: true),
    ]);
    expect(l.where((x) => x.back), isEmpty);
    expect(metres(l), closeTo(300, 20));
  });

  test('a different way back is drawn, and joins the trail', () {
    final out = walk([(0, 0), (0, 300)]);
    final pts = [
      ...out,
      ...walk([(100, 300), (100, 0), (0, 0)]),
    ];
    final l = drawnOnce(pts, [
      const RouteLeg(0, back: false),
      RouteLeg(out.length, back: true),
    ]);
    final back = l.where((x) => x.back).toList();
    expect(metres(back), closeTo(500, 25));
    expect(distanceBetween(back.last.points.last, pts.first), lessThan(12));
  });

  test('paths 25 m apart stay two paths', () {
    final out = walk([(0, 0), (0, 300)]);
    final pts = [
      ...out,
      ...walk([(25, 300), (25, 0)]),
    ];
    final l = drawnOnce(pts, [
      const RouteLeg(0, back: false),
      RouteLeg(out.length, back: true),
    ]);
    expect(metres(l.where((x) => x.back)), greaterThan(280));
  });

  test('a short side street, in and out, is one line', () {
    final pts = walk([
      (0, 0),
      (0, 100),
      (30, 100),
      (30, 105),
      (0, 105),
      (0, 200),
    ]);
    expect(metres(drawnOnce(pts, RouteLeg.single)), closeTo(230, 25));
  });

  test('crossing the trail leaves no hole', () {
    final pts = walk([(0, 0), (0, 200), (100, 200), (100, 100), (-150, 100)]);
    final l = drawnOnce(pts, RouteLeg.single);
    expect(l.single.points, pts);
  });

  test('hairpins 40 m apart are all drawn', () {
    final pts = walk([
      (0, 0),
      (200, 0),
      (200, 40),
      (0, 40),
      (0, 80),
      (200, 80),
    ]);
    expect(
      metres(drawnOnce(pts, RouteLeg.single)),
      closeTo(trailDistance(pts), 5),
    );
  });

  test('nothing is drawn across a gap', () {
    final pts = [
      ...walk([(0, 0), (0, 100)]),
      at(300, 100).afterGap(),
      ...walk([(308, 100), (400, 100)]),
    ];
    final l = drawnOnce(pts, RouteLeg.single);
    expect(l, hasLength(2));
    expect(l.last.points.first, same(pts.firstWhere((p) => p.gap)));
  });

  test('every place walked is near a drawn line', () {
    final r = math.Random(3);
    final pts = walk([
      for (var i = 0; i < 40; i++) (r.nextDouble() * 400, r.nextDouble() * 400),
    ]);
    final lines = drawnOnce(pts, RouteLeg.single);
    final drawn = [
      for (final l in lines)
        for (var i = 1; i < l.points.length; i++)
          for (var k = 0; k <= 4; k++)
            (
              l.points[i - 1].lat +
                  (l.points[i].lat - l.points[i - 1].lat) * k / 4,
              l.points[i - 1].lon +
                  (l.points[i].lon - l.points[i - 1].lon) * k / 4,
            ),
    ];
    for (final p in pts) {
      final near = drawn
          .map(
            (d) => distanceBetween(
              p,
              TrackPoint(lat: d.$1, lon: d.$2, accuracyM: 1, time: p.time),
            ),
          )
          .reduce(math.min);
      expect(near, lessThan(sameWayM + 12));
    }
  });

  test('a whole day of walking is quick', () {
    final r = math.Random(1);
    final pts = walk([
      for (var i = 0; i < 150; i++)
        (r.nextDouble() * 3000, r.nextDouble() * 3000),
    ]);
    final w = Stopwatch()..start();
    drawnOnce(pts, RouteLeg.single);
    // ignore: avoid_print
    print(
      '${trailDistance(pts).round()} m, ${pts.length} points: '
      '${w.elapsedMilliseconds} ms',
    );
    expect(w.elapsedMilliseconds, lessThan(3000));
  });
}
