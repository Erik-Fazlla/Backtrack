import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/trail_guide.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:flutter_test/flutter_test.dart';

/// The walk of 2026-12-31: twice off the trail and back. The log stays here.
/// The walker found the way back by road, so the arrow should agree with the
/// roads they really walked.
void main() {
  final f = File(
      'test/real_logs/phone_20261231/sessions/follow_20261231_121457.jsonl');
  test('real walk: the arrow follows the roads walked', () async {
    final lines = [for (final l in f.readAsLinesSync()) jsonDecode(l) as Map];
    final trail = [
      for (final (i, c) in (lines.first['trail'] as List).indexed)
        TrackPoint(
            lat: (c as List)[0] as double,
            lon: c[1] as double,
            accuracyM: 3,
            time: DateTime.utc(2026, 1, 1, 0, 0, i))
    ];
    final fixes = [
      for (final l in lines)
        if (l.containsKey('lat'))
          TrackPoint.fromJson(l.cast<String, Object?>())
    ];
    final gps = StreamController<TrackPoint>.broadcast(sync: true);
    final t = TrailFollower(positions: () => gps.stream);
    await t.start(trail: trail, title: 'x');
    final now = <double>[], before = <double>[];
    for (var i = 0; i + 10 < fixes.length; i++) {
      gps.add(fixes[i]);
      final pos = t.pos, me = t.me;
      if (pos == null || me == null || pos.offTrailM < 20) continue;
      final later = fixes[i + 8];
      if (distanceBetween(me, later) < 6) continue;
      final walked = bearingDeg(me, later);
      final offLater = t.guide!.locate(later).offTrailM;
      if ((offLater - pos.offTrailM).abs() < 3) continue;
      // Going away: the road back is the one just taken, the other way.
      final back = offLater < pos.offTrailM ? walked : walked + 180;
      now.add(relativeAngle(bearingDeg(me, t.aim!), back).abs());
      final old = t.guide!.pointAtAlong(pos.alongM - 30);
      before.add(relativeAngle(bearingDeg(me, old), back).abs());
    }
    double median(List<double> v) => (v..sort())[v.length ~/ 2];
    double worst(List<double> v) => v.reduce((a, b) => a > b ? a : b);
    final report = 'n ${now.length}: arrow off by ${median(now).round()} '
        '(max ${worst(now).round()}), before ${median(before).round()} '
        '(max ${worst(before).round()})';
    // ignore: avoid_print
    print(report);
    expect(now.length, greaterThan(20));
    expect(median(now), lessThan(20));
    expect(median(before), greaterThan(35));
    await t.stop();
  }, skip: f.existsSync() ? null : 'no local log');
}
