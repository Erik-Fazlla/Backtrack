import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/route.dart';
import 'package:backtrack/core/trail_guide.dart';
import 'package:flutter_test/flutter_test.dart';

import 'core/trail_alarm_test.dart' as alarm;

/// Real walks joined into journeys with a turn-off: out along one walk, half
/// way back (on its real, unfiltered GPS), then off along another one.
void main() {
  final dir = Directory('test/real_logs');
  final paths = dir.existsSync()
      ? [
          for (final f in dir.listSync(recursive: true).whereType<File>())
            if (f.uri.pathSegments.last.startsWith('session_') &&
                f.lengthSync() > 10000)
              f.path.replaceAll('\\', '/')
        ]
      : <String>[];
  if (paths.length < 2) {
    test('real branches', () {}, skip: 'no local logs');
    return;
  }

  List<TrackPoint> load(String path) => [
        for (final l in File(path).readAsLinesSync())
          if (l.contains('"lat"') && !l.contains('"pre"') && !l.contains('"start"'))
            TrackPoint.fromJson(jsonDecode(l) as Map<String, Object?>)
      ];
  final t0 = DateTime.utc(2026, 12, 30);

  /// The same walk the other way round.
  List<TrackPoint> reversed(List<TrackPoint> raw) => [
        for (final p in raw.reversed)
          if (p.accuracyM <= 25)
            TrackPoint(
                lat: p.lat,
                lon: p.lon,
                accuracyM: p.accuracyM,
                time: t0.add(raw.last.time.difference(p.time)))
      ];

  /// The same walk, moved to begin at [to].
  List<TrackPoint> movedTo(
          TrackPoint to, TrackPoint from, List<TrackPoint> pts) =>
      [
        for (final p in pts)
          TrackPoint(
              lat: p.lat + to.lat - from.lat,
              lon: p.lon + to.lon - from.lon,
              accuracyM: p.accuracyM,
              time: p.time)
      ];

  for (final late in [false, true]) {
    for (var i = 0; i < paths.length; i++) {
      final a = paths[i], b = paths[(i + 1) % paths.length];
      test('${a.split('/').last} then ${b.split('/').last}'
          '${late ? ', button pressed early' : ''}', () {
        String raw(String s) => s.replaceFirst('/session_', '/raw_');
        final out = load(a);
        final backRaw = reversed(load(raw(a)));
        final half = backRaw.sublist(0, backRaw.length ~/ 2);
        final branch = load(b);
        final second = movedTo(half.last, branch.first, branch);

        final points = [...out, ...half, ...second];
        var legs = turn(RouteLeg.single, back: true, count: out.length);
        // Pressed at the turn-off, or half way down to it.
        final press = late ? half.length ~/ 2 : half.length;
        legs = turn(legs, back: false, count: out.length + press);
        final home = wayHome(points, legs);

        expect(home.line.first, out.first);
        expect(home.line.last, second.last);
        final widest = [out, second].map(maxGap).reduce((x, y) => x > y ? x : y);
        expect(maxGap(home.line), lessThan(widest + 30));
        // Not over the first destination again.
        expect(trailDistance(home.line),
            lessThan(trailDistance(out) + trailDistance(second) + 30));

        // Turned off from a side street: the way home is the trail, not that
        // side street, so walking it back rightly warns.
        if (TrailGuide(home.line).locate(half.last).offTrailM > 20) return;

        // Walked home on the real GPS of the second walk: no warnings.
        final homeRaw =
            movedTo(half.last, branch.first, reversed(load(raw(b))));
        final heard = alarm.walk(home.line, homeRaw);
        printOnFailure('$heard');
        expect(heard, isEmpty);
      });
    }
  }
}
