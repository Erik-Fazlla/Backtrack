import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/steps_back.dart';
import 'package:backtrack/core/trail_guide.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const mLat = 1 / 111195.0;
  const mLon = 1 / (111195.0 * 0.7880107536067219);
  TrackPoint at(double n, double e) => TrackPoint(
      lat: 38 + n * mLat,
      lon: 23.7 + e * mLon,
      accuracyM: 4,
      time: DateTime.utc(2026));

  test('round a corner: leads back round it, not across the block', () {
    // Trail runs north along e = 0. East 60 m, then north 60 m.
    final s = StepsBack()..onTrail(at(0, 0), at(0, 0));
    for (var e = 16.0; e <= 60; e += 2) {
      s.offTrail(at(0, e), e);
    }
    for (var n = 2.0; n <= 60; n += 2) {
      s.offTrail(at(n, 60), 60);
    }
    final me = at(60, 60);
    expect(bearingDeg(me, s.aim(me)!), closeTo(180, 2));
    expect(s.lengthM, closeTo(120, 6));

    // Walking back: the line gets shorter, then points west to the trail.
    for (var n = 58.0; n >= 0; n -= 2) {
      s.offTrail(at(n, 60), 60);
    }
    expect(s.lengthM, closeTo(60, 10));
    for (var e = 58.0; e >= 16; e -= 2) {
      s.offTrail(at(0, e), e);
      expect(bearingDeg(at(0, e), s.aim(at(0, e))!), closeTo(270, 25));
    }
  });

  test('a long detour is given up for the straight line, until back', () {
    final s = StepsBack()..onTrail(at(0, 0), at(0, 0));
    for (var e = 4.0; e <= 40; e += 4) {
      s.offTrail(at(0, e), e);
    }
    for (var n = 4.0; n <= 200; n += 4) {
      s.offTrail(at(n, 40), 40); // beside the trail
    }
    expect(s.aim(at(200, 40)), isNull);
    s.offTrail(at(204, 40), 40);
    expect(s.aim(at(204, 40)), isNull);
    s.onTrail(at(200, 0), at(200, 0));
    s.offTrail(at(200, 20), 20);
    expect(s.aim(at(200, 20)), isNotNull);
  });

  test('coming back by another road: no longer sent back the old way', () {
    final s = StepsBack()..onTrail(at(0, 0), at(0, 0));
    for (var e = 4.0; e <= 60; e += 2) {
      s.offTrail(at(0, e), e);
    }
    for (var n = 2.0; n <= 50; n += 2) {
      s.offTrail(at(n, 60), 60);
    }
    for (var e = 58.0; e > 53; e -= 2) {
      s.offTrail(at(50, e), e);
    }
    expect(s.aim(at(50, 54)), isNotNull); // not sure yet
    s.offTrail(at(50, 52), 52);
    expect(s.aim(at(50, 52)), isNull);
  });

  test('a GPS gap is not ground you walked', () {
    final s = StepsBack()..onTrail(at(0, 0), at(0, 0));
    s.offTrail(at(0, 80), 80);
    expect(s.aim(at(0, 80)), isNull);
  });

  test('never been on the trail: no steps', () {
    final s = StepsBack()..offTrail(at(0, 50), 50);
    expect(s.aim(at(0, 50)), isNull);
  });

  test('far off, the arrow points at the line, not along it', () {
    final g = TrailGuide([for (var n = 0; n <= 300; n += 10) at(n.toDouble(), 0)]);
    double aim(double e) {
      final me = at(150, e);
      return bearingDeg(me, g.aimPoint(g.locate(me), towardStart: true));
    }

    expect(aim(0.5), closeTo(180, 3));
    expect(aim(46), closeTo(270, 1)); // was 237: 33 degrees past it
    expect(aim(17), inInclusiveRange(205, 230)); // a path beside the trail
  });
}
