import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/trail_guide.dart';
import 'package:flutter_test/flutter_test.dart';

const mLat = 1 / 111195.0;
const lat0 = 38.0, lon0 = 23.7;
final mLon = 1 / (111195.0 * 0.7880107536067219); // cos(38°)

TrackPoint at(double northM, double eastM, {int sec = 0}) => TrackPoint(
      lat: lat0 + northM * mLat,
      lon: lon0 + eastM * mLon,
      accuracyM: 3,
      time: DateTime.utc(2026).add(Duration(seconds: sec)),
    );

void main() {
  // L-shaped trail: 100 m north, then 100 m east.
  final trail = [
    for (var n = 0; n <= 100; n += 10) at(n.toDouble(), 0),
    for (var e = 10; e <= 100; e += 10) at(100, e.toDouble()),
  ];

  group('TrailGuide.locate', () {
    final g = TrailGuide(trail);

    test('length', () => expect(g.lengthM, closeTo(200, 0.5)));

    test('on the trail: ~0 m off, along-distance correct', () {
      final r = g.locate(at(50, 0));
      expect(r.offTrailM, closeTo(0, 0.5));
      expect(r.alongM, closeTo(50, 0.5));
      expect(r.progress, closeTo(0.25, 0.01));
    });

    test('beside the trail: perpendicular distance', () {
      final r = g.locate(at(30, -25)); // 25 m west of first leg
      expect(r.offTrailM, closeTo(25, 0.5));
      expect(r.alongM, closeTo(30, 0.5));
    });

    test('second leg', () {
      final r = g.locate(at(110, 60)); // 10 m north of east leg
      expect(r.offTrailM, closeTo(10, 0.5));
      expect(r.alongM, closeTo(160, 0.5));
    });

    test('remaining distance back to the start is along the trail', () {
      final r = g.locate(at(100, 60));
      expect(r.alongM, closeTo(160, 0.5));
      expect(g.remainingM(r, towardStart: true), closeTo(160, 0.5));
      expect(g.remainingM(r, towardStart: false), closeTo(40, 0.5));
    });
  });

  group('pointAtAlong (where the arrow aims)', () {
    final g = TrailGuide(trail);

    test('interpolates along the trail and clamps at the ends', () {
      final p = g.pointAtAlong(130); // 30 m into the east leg
      expect(distanceBetween(p, at(100, 30)), lessThan(0.5));
      expect(distanceBetween(g.pointAtAlong(-50), trail.first), lessThan(0.5));
      expect(distanceBetween(g.pointAtAlong(999), trail.last), lessThan(0.5));
    });

    test('heading back: aims 30 m behind you along the trail', () {
      final here = g.locate(at(100, 60));
      final aim = g.aimPoint(here, towardStart: true, aheadM: 30);
      expect(distanceBetween(aim, at(100, 30)), lessThan(0.5));
      final aimEnd = g.aimPoint(here, towardStart: false, aheadM: 30);
      expect(distanceBetween(aimEnd, at(100, 90)), lessThan(0.5));
    });
  });

  group('bearing', () {
    test('compass directions', () {
      expect(bearingDeg(at(0, 0), at(100, 0)), closeTo(0, 0.5));
      expect(bearingDeg(at(0, 0), at(0, 100)), closeTo(90, 0.5));
      expect(bearingDeg(at(0, 0), at(-100, 0)), closeTo(180, 0.5));
      expect(bearingDeg(at(0, 0), at(0, -100)), closeTo(270, 0.5));
    });

    test('arrow angle relative to where you face', () {
      // target north, facing east -> arrow points left (-90)
      expect(relativeAngle(0, 90), closeTo(-90, 0.01));
      expect(relativeAngle(350, 10), closeTo(-20, 0.01));
      expect(relativeAngle(10, 350), closeTo(20, 0.01));
    });
  });

  group('a trail that passes the same place twice', () {
    // 200 m north and 190 m back, 6 m to the side.
    final outAndBack = TrailGuide([
      for (var n = 0; n <= 200; n += 10) at(n.toDouble(), 0),
      for (var n = 200; n >= 10; n -= 10) at(n.toDouble(), 6),
    ]);

    test('stays on the part you were on', () {
      final way = outAndBack.locate(at(100, 6));
      expect(way.alongM, closeTo(306, 1));
      // Noise puts you closer to the other part.
      final next = outAndBack.locate(at(98, 1), near: way);
      expect(next.alongM, closeTo(308, 1));
      expect(outAndBack.locate(at(98, 1)).alongM, closeTo(98, 1));
    });

    test('switches when another part is clearly closer', () {
      final way = outAndBack.locate(at(12, 6));
      expect(outAndBack.locate(at(-9, 0), near: way).alongM, closeTo(0, 1));
    });

    test('shortest distance left looks at both parts', () {
      final p = at(100, 6);
      final pos = outAndBack.locate(p);
      expect(outAndBack.shortestRemainingM(p, pos, towardStart: true),
          closeTo(85, 5));
    });
  });
}
