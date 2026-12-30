import 'dart:math' as math;

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/route.dart';
import 'package:backtrack/core/trail_guide.dart';
import 'package:flutter_test/flutter_test.dart';

const _mLat = 1 / 111195.0;
final _mLon = _mLat / math.cos(38 * math.pi / 180);
var _t = 0;

TrackPoint at(double n, double e) => TrackPoint(
    lat: 38 + n * _mLat,
    lon: 23 + e * _mLon,
    accuracyM: 5,
    time: DateTime.utc(2026, 12, 30).add(Duration(seconds: _t++)));

/// A walk through [corners], a point every 5 m, without the first corner.
List<TrackPoint> walk(List<(double, double)> corners) {
  final out = <TrackPoint>[];
  for (var i = 1; i < corners.length; i++) {
    final (n0, e0) = corners[i - 1];
    final (n1, e1) = corners[i];
    final d = math.sqrt(math.pow(n1 - n0, 2) + math.pow(e1 - e0, 2));
    final steps = (d / 5).round();
    for (var k = 1; k <= steps; k++) {
      out.add(at(n0 + (n1 - n0) * k / steps, e0 + (e1 - e0) * k / steps));
    }
  }
  return out;
}

class Hike {
  Hike() {
    points.add(at(0, 0));
  }
  final points = <TrackPoint>[];
  List<RouteLeg> legs = RouteLeg.single;
  void go(List<(double, double)> corners) => points.addAll(walk(corners));
  void back() => legs = turn(legs, back: true, count: points.length);
  void off() => legs = turn(legs, back: false, count: points.length);
  WayHome get home => wayHome(points, legs);
}

/// How close [line] comes to a place.
double near(List<TrackPoint> line, double n, double e) =>
    TrailGuide(line).locate(at(n, e)).offTrailM;

void main() {
  test('one way out: the way home is the trail itself', () {
    final h = Hike()..go([(0, 0), (500, 0)]);
    expect(h.home.line, h.points);
    expect(h.home.alongM, closeTo(500, 1));
  });

  test('on the way back: same line, and where you are on it', () {
    final h = Hike()..go([(0, 0), (500, 0)]);
    final out = h.home.line.length;
    h
      ..back()
      ..go([(500, 0), (300, 0)]);
    expect(h.home.line.length, out);
    expect(h.home.alongM, closeTo(300, 2));
  });

  test('peak 2: home over the turn-off, not over peak 1', () {
    final h = Hike()
      ..go([(0, 0), (1000, 0)])
      ..back()
      ..go([(1000, 0), (400, 0)])
      ..off()
      ..go([(400, 0), (400, 600)]);
    final w = h.home;
    expect(trailDistance(w.line), closeTo(1000, 3));
    expect(near(w.line, 1000, 0), greaterThan(500));
    expect(near(w.line, 400, 0), lessThan(2));
    expect(w.line.first, h.points.first);
    expect(w.line.last, h.points.last);
    expect(maxGap(w.line), lessThan(11));
  });

  test('pressed first, turned off 300 m later: not back up to the button', () {
    final h = Hike()
      ..go([(0, 0), (1000, 0)])
      ..back()
      ..go([(1000, 0), (700, 0)])
      ..off()
      ..go([(700, 0), (400, 0), (400, 600)]);
    final w = h.home;
    expect(trailDistance(w.line), closeTo(1000, 5));
    expect(near(w.line, 700, 0), greaterThan(250));
    expect(w.line.last, h.points.last);
    expect(maxGap(w.line), lessThan(11));
  });

  test('pressed first, a narrow fork later: cut at the fork', () {
    final h = Hike()
      ..go([(0, 0), (1000, 0)])
      ..back()
      ..go([(1000, 0), (700, 0)])
      ..off()
      ..go([(700, 0), (500, 0), (300, 60), (300, 500)]);
    final w = h.home;
    expect(near(w.line, 700, 0), greaterThan(150));
    expect(near(w.line, 400, 30), lessThan(2));
    expect(maxGap(w.line), lessThan(12));
  });

  test('pressed off the trail, back to it and on: no spur', () {
    final h = Hike()
      ..go([(0, 0), (1000, 0)])
      ..back()
      ..go([(1000, 0), (700, 0), (700, 200)])
      ..off()
      ..go([(700, 200), (700, 0), (400, 0), (400, -300)]);
    expect(trailDistance(h.home.line), closeTo(700, 25));
  });

  test('pressed by accident and walked on: shorter way home, no detour', () {
    final h = Hike()
      ..go([(0, 0), (1000, 0)])
      ..back()
      ..go([(1000, 0), (700, 0)])
      ..off()
      ..go([(700, 0), (400, 0)])
      ..back();
    expect(trailDistance(h.home.line), closeTo(400, 5));
    // Even all the way to the start.
    final all = Hike()
      ..go([(0, 0), (500, 0)])
      ..back()
      ..go([(500, 0), (300, 0)])
      ..off()
      ..go([(300, 0), (0, 0)])
      ..back();
    expect(all.home.line.length, greaterThanOrEqualTo(2));
    expect(trailDistance(all.home.line), lessThan(10));
  });

  test('three peaks, the third from the way back from the second', () {
    final h = Hike()
      ..go([(0, 0), (1000, 0)])
      ..back()
      ..go([(1000, 0), (400, 0)])
      ..off()
      ..go([(400, 0), (400, 600)])
      ..back()
      ..go([(400, 600), (400, 300)])
      ..off()
      ..go([(400, 300), (900, 300)]);
    final w = h.home;
    expect(trailDistance(w.line), closeTo(400 + 300 + 500, 4));
    expect(near(w.line, 400, 600), greaterThan(250));
    expect(maxGap(w.line), lessThan(11));
  });

  test('third peak after passing the second turn-off', () {
    final h = Hike()
      ..go([(0, 0), (1000, 0)])
      ..back()
      ..go([(1000, 0), (400, 0)])
      ..off()
      ..go([(400, 0), (400, 600)])
      ..back()
      ..go([(400, 600), (400, 0), (200, 0)])
      ..off()
      ..go([(200, 0), (200, -300)]);
    expect(trailDistance(h.home.line), closeTo(500, 4));
  });

  test('mistaken taps leave no trace', () {
    final h = Hike()
      ..go([(0, 0), (500, 0)])
      ..back()
      ..go([(500, 0), (300, 0)]);
    final legs = h.legs, line = h.home.line;
    h
      ..off()
      ..back();
    expect(h.legs, legs);
    expect(h.home.line.length, line.length);
    // Turned off, not a step yet: still a complete way home.
    h.off();
    expect(h.home.line.length, line.length);
    expect(h.home.alongM, closeTo(300, 2));
  });

  test('turned off after a few steps: home has no gap', () {
    final h = Hike()
      ..go([(0, 0), (500, 0)])
      ..back()
      ..go([(500, 0), (300, 0)])
      ..off()
      ..go([(300, 0), (300, 5)])
      ..back();
    expect(trailDistance(h.home.line), closeTo(305, 3));
    expect(h.home.line.length, greaterThan(2));
  });

  test('already off the trail when pressing New destination', () {
    final h = Hike()
      ..go([(0, 0), (500, 0)])
      ..back()
      ..go([(500, 0), (300, 0), (300, 200)])
      ..off()
      ..go([(300, 200), (600, 200)]);
    final w = h.home;
    expect(trailDistance(w.line), closeTo(300 + 200 + 300, 5));
    expect(maxGap(w.line), lessThan(26));
    expect(near(w.line, 300, 100), lessThan(2));
  });

  test('never came back to the trail at all', () {
    final h = Hike()
      ..go([(0, 0), (500, 0)])
      ..back()
      ..go([(500, 0), (500, 300)])
      ..off()
      ..go([(500, 300), (800, 300)]);
    final w = h.home;
    expect(trailDistance(w.line), closeTo(500 + 300 + 300, 5));
    expect(maxGap(w.line), lessThan(26));
  });

  test('a trail that crosses itself is cut on the part you walked', () {
    // Loop: north, east, south, then west across the first leg at (200, 0).
    final h = Hike()
      ..go([(0, 0), (600, 0), (600, 300), (200, 300), (200, -300)])
      ..back()
      ..go([(200, -300), (200, 0)])
      ..off()
      ..go([(200, 0), (100, 100)]);
    final full = 600 + 300 + 400 + 300 + math.sqrt(2) * 100;
    expect(trailDistance(h.home.line), closeTo(full, 25));
  });

  test('parts are drawn without gaps and add up', () {
    final h = Hike()
      ..go([(0, 0), (500, 0)])
      ..back()
      ..go([(500, 0), (300, 0)])
      ..off()
      ..go([(300, 0), (300, 200)])
      ..back()
      ..go([(300, 200), (300, 0), (0, 0)]);
    final out = legLines(h.points, h.legs, back: false);
    final back = legLines(h.points, h.legs, back: true);
    expect((out.length, back.length), (2, 2));
    expect(back.first.first, out.first.last);
    expect(out.last.first, back.first.last);
    expect(legDistance(h.points, h.legs, back: false), closeTo(700, 2));
    expect(legDistance(h.points, h.legs, back: true), closeTo(700, 2));
    expect(trailDistance(h.points), closeTo(1400, 3));
  });

  test('drawing only the first block of a longer journey', () {
    final h = Hike()
      ..go([(0, 0), (500, 0)])
      ..back()
      ..go([(500, 0), (0, 0)]);
    final some = h.points.sublist(0, 50);
    expect(legLines(some, h.legs, back: false).single.length, 50);
    expect(legLines(some, h.legs, back: true), isEmpty);
  });

  test('long hike: worked out fast enough for a tap', () {
    final h = Hike()
      ..go([(0, 0), (20000, 0)])
      ..back()
      ..go([(20000, 0), (3000, 0)])
      ..off()
      ..go([(3000, 0), (3000, 8000)]);
    final w = Stopwatch()..start();
    expect(trailDistance(h.home.line), closeTo(11000, 20));
    expect(w.elapsedMilliseconds, lessThan(3000));
    printOnFailure('${w.elapsedMilliseconds} ms');
  });
}
