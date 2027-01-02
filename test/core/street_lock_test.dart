import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/leaving.dart';
import 'package:backtrack/core/street_lock.dart';
import 'package:backtrack/core/trail_alarm.dart';
import 'package:backtrack/core/trail_cues.dart';
import 'package:backtrack/core/trail_guide.dart';
import 'package:flutter_test/flutter_test.dart';

import 'trail_alarm_test.dart' show at, steps;

void main() {
  final t0 = DateTime.utc(2027);
  DateTime sec(int s) => t0.add(Duration(seconds: s));

  /// Feeds one direction a second; returns the lock and the next second.
  (StreetLock, int) fed(List<double> deg, {double v = 1}) {
    final l = StreetLock();
    for (final (s, d) in deg.indexed) {
      l.add(d, v, sec(s));
    }
    return (l, deg.length);
  }

  final free = [for (var i = 0; i < 10; i++) 290 + i * 1.37];

  test('exact repeats of a whole direction are a street', () {
    final (l, n) = fed([...free, 298, 298, 298, 298]);
    expect(l.heldAt(sec(n)), isTrue);
    expect(l.heldAt(sec(n + 10)), isTrue);
    expect(l.heldAt(sec(n + 20)), isFalse);
  });

  test('measured directions are not', () {
    expect(fed(free).$1.heldAt(sec(10)), isFalse);
    expect(fed([...free, 298, 298]).$1.heldAt(sec(12)), isFalse);
    expect(fed([...free, 298.4, 298.4, 298.4, 298.4]).$1.heldAt(sec(14)),
        isFalse);
  });

  test('a phone that only gives whole degrees keeps the strict limits', () {
    final (l, n) =
        fed([for (var i = 0; i < 10; i++) 290.0 + i, 298, 298, 298, 298, 298]);
    expect(l.heldAt(sec(n)), isFalse);
  });

  test('standing still is no street', () {
    expect(fed([...free, 298, 298, 298, 298], v: 0).$1.heldAt(sec(14)), isFalse);
  });

  group('beside a trail', () {
    List<TrailWarning> walked(double offM, {required bool street}) {
      final a = TrailAlarm();
      return [
        for (var s = 0; s < 30; s++)
          ?a.update(
              offTrailM: s < 3 ? 0 : offM,
              nearestM: s < 3 ? 0 : offM,
              accuracyM: 4,
              remainingM: 100,
              shortestM: 100,
              street: street,
              time: sec(s)),
      ];
    }

    test('of a street 31 m says nothing, 37 m and 46 m warn', () {
      expect(walked(31, street: true), isEmpty);
      expect(walked(37, street: true), contains(TrailWarning.drifting));
      expect(walked(46, street: true), contains(TrailWarning.offTrail));
    });

    test('of a path the limit stays 20 m', () {
      expect(walked(21, street: false), contains(TrailWarning.drifting));
      expect(walked(31, street: false), contains(TrailWarning.offTrail));
    });
  });

  group('walking', () {
    /// (north, east) corners beside a trail running north at east 0.
    bool left(List<(double, double)> way) {
      final l = Leaving();
      final g = TrailGuide(steps([(0, 0), (400, 0)]));
      var out = false;
      for (final p in steps(way)) {
        out = l.add(p, g.locate(p).offTrailM);
      }
      return out;
    }

    test('straight away from the trail is leaving it', () {
      expect(left([(0, 0), (100, 0), (100, 24)]), isTrue);
      // Standing or walking along out there does not change that.
      expect(left([(0, 0), (100, 0), (100, 24), (180, 24)]), isTrue);
      expect(left([(0, 0), (100, 0), (100, 24), (100, 5)]), isFalse);
    });

    test('along a line that slides away is not', () {
      expect(left([(0, 0), (100, 0), (150, 30)]), isFalse);
      expect(left([(0, 18), (200, 28)]), isFalse);
    });
  });

  test('only the trail near the marks counts as street', () {
    final t = steps([(0, 0), (300, 0)]);
    final g = TrailGuide([
      for (final p in t)
        distanceBetween(t.first, p) < 100 ? p.onStreet() : p
    ]);
    expect(g.streetAt(50), isTrue);
    expect(g.streetAt(115), isTrue);
    expect(g.streetAt(140), isFalse);
    // The arrow keeps along the street where the line is beside it.
    final me = at(50, 28);
    final aim = g.aimPoint(g.locate(me), towardStart: false);
    expect(aim.lat, greaterThan(at(60, 0).lat));
  });

  test('a slight bend is spoken on a path, not on a street', () {
    List<TrailCue> cues(List<(double, double)> way, {required bool street}) =>
        trailCues([
          for (final p in steps(way)) street ? p.onStreet() : p
        ], const [], junctions: [
          Junction(at(100, 0), const [0, 120, 180])
        ]).where((c) => c.angleDeg != 0).toList();
    const slight = [(0.0, 0.0), (100.0, 0.0), (180.0, 75.0)];
    const corner = [(0.0, 0.0), (100.0, 0.0), (100.0, 100.0)];
    expect(cues(slight, street: false).single.say, contains('slightly right'));
    expect(cues(slight, street: true), isEmpty);
    expect(cues(corner, street: true).single.say, 'the trail goes right');
  });
}
