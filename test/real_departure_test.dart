import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/trail_alarm.dart';
import 'package:flutter_test/flutter_test.dart';

import 'core/trail_alarm_test.dart' as alarm;

/// The walk of 2026-12-31, which left the trail twice on purpose. Its GPS log
/// stays on this PC.
void main() {
  final f = File(
      'test/real_logs/phone_20261231/sessions/follow_20261231_121457.jsonl');
  test('real walk off the trail: told by 25 m, strongly by 34 m, twice', () {
    final lines = [for (final l in f.readAsLinesSync()) jsonDecode(l) as Map];
    final trail = [
      for (final c in lines.first['trail'] as List)
        TrackPoint(
            lat: (c as List)[0] as double,
            lon: c[1] as double,
            accuracyM: 3,
            time: DateTime.utc(2026))
    ];
    final heard = alarm.walk(trail, [
      for (final l in lines)
        if (l.containsKey('lat'))
          TrackPoint.fromJson(l.cast<String, Object?>())
    ]);
    printOnFailure('$heard');
    final nudges =
        heard.where((h) => h.warning == TrailWarning.drifting).toList();
    expect(nudges.map((h) => h.offM), everyElement(lessThan(25)));
    expect(nudges.length, 2);
    final strong = [
      for (var i = 1; i < heard.length; i++)
        if (heard[i].warning == TrailWarning.offTrail &&
            heard[i - 1].warning == TrailWarning.drifting)
          heard[i]
    ];
    expect(strong.map((h) => h.offM), everyElement(lessThan(34)));
    expect(strong.length, 2);
    expect(heard.where((h) => h.warning == TrailWarning.wrongWay), isEmpty);
  }, skip: f.existsSync() ? null : 'no local log');
}
