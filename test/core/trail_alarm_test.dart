import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/kalman.dart';
import 'package:backtrack/core/point_filter.dart';
import 'package:backtrack/core/trail_alarm.dart';
import 'package:backtrack/core/trail_guide.dart';
import 'package:flutter_test/flutter_test.dart';

const mLat = 1 / 111195.0;
const lat0 = 38.0, lon0 = 23.7;
final mLon = 1 / (111195.0 * 0.7880107536067219); // cos(38°)
final t0 = DateTime.utc(2026);

TrackPoint at(double northM, double eastM, {double sec = 0, double acc = 4}) =>
    TrackPoint(
      lat: lat0 + northM * mLat,
      lon: lon0 + eastM * mLon,
      accuracyM: acc,
      time: t0.add(Duration(milliseconds: (sec * 1000).round())),
    );

typedef Heard = ({TrailWarning warning, double offM, int sec});

/// Walks [path] exactly as guiding does and returns every warning.
List<Heard> walk(List<TrackPoint> trail, List<TrackPoint> path,
    {bool towardStart = true}) {
  final guide = TrailGuide(trail);
  final alarm = TrailAlarm();
  final filter = PointFilter();
  final smoother = PositionSmoother();
  TrailPosition? pos;
  final out = <Heard>[];
  for (final raw in path) {
    if (!filter.accept(raw)) continue;
    final me = smoother.update(raw);
    pos = guide.locate(me, near: pos);
    final w = alarm.update(
      offTrailM: pos.offTrailM,
      nearestM: guide.locate(me).offTrailM,
      accuracyM: me.accuracyM,
      remainingM: guide.remainingM(pos, towardStart: towardStart),
      shortestM:
          guide.shortestRemainingM(me, pos, towardStart: towardStart),
      time: me.time,
    );
    if (w != null) {
      out.add((
        warning: w,
        offM: pos.offTrailM,
        sec: raw.time.difference(path.first.time).inSeconds,
      ));
    }
  }
  return out;
}

/// Points every second along straight lines between [corners] (north, east).
List<TrackPoint> steps(List<(double, double)> corners,
    {double speed = 1.4, double acc = 4}) {
  final out = <TrackPoint>[at(corners.first.$1, corners.first.$2, acc: acc)];
  for (var i = 1; i < corners.length; i++) {
    final a = corners[i - 1], b = corners[i];
    final len = distanceBetween(at(a.$1, a.$2), at(b.$1, b.$2));
    final n = (len / speed).ceil();
    for (var k = 1; k <= n; k++) {
      out.add(at(a.$1 + (b.$1 - a.$1) * k / n, a.$2 + (b.$2 - a.$2) * k / n,
          sec: out.length.toDouble(), acc: acc));
    }
  }
  return out;
}

void main() {
  // 600 m straight north.
  final trail = [for (var n = 0; n <= 600; n += 10) at(n.toDouble(), 0)];
  List<TrailWarning> kinds(List<Heard> h) => [for (final x in h) x.warning];

  test('leaving the trail: told by 25 m, strongly by 34 m', () {
    final h = walk(trail, steps([(600, 0), (400, 0), (400, 60)]));
    expect(kinds(h).take(2), [TrailWarning.drifting, TrailWarning.offTrail]);
    expect(h[0].offM, lessThan(25));
    expect(h[1].offM, lessThan(34));
  });

  test('keeps warning every 15 s while you walk on off the trail', () {
    final h = walk(trail, steps([(600, 0), (400, 0), (400, 200)]));
    final strong =
        h.where((x) => x.warning == TrailWarning.offTrail).toList();
    expect(strong.length, greaterThanOrEqualTo(4));
    expect(strong[1].sec - strong[0].sec, closeTo(15, 1));
  });

  test('quiet while you walk back, then says you are on the trail', () {
    final h = walk(
        trail, steps([(600, 0), (400, 0), (400, 90), (400, 0), (300, 0)]));
    final turn = ((200 + 90) / 1.4).round();
    expect(kinds(h.where((x) => x.sec > turn + 12).toList()),
        [TrailWarning.backOnTrail]);
  });

  test('one jump of the GPS says nothing', () {
    final path = steps([(600, 0), (300, 0)]);
    path[60] = at(520, 40, sec: 60);
    expect(walk(trail, path), isEmpty);
  });

  test('beside the trail on the other pavement says nothing', () {
    expect(walk(trail, steps([(600, 14), (50, 14)])), isEmpty);
  });

  test('poor GPS needs more distance', () {
    final good = walk(trail, steps([(600, 0), (500, 0), (500, 60)]));
    final poor =
        walk(trail, steps([(600, 0), (500, 0), (500, 60)], acc: 20));
    expect(poor.first.offM, greaterThan(good.first.offM));
  });

  test('walking away from the start on the trail', () {
    final h = walk(trail, steps([(300, 0), (260, 0), (420, 0)]));
    expect(h.first.warning, TrailWarning.wrongWay);
    // 40 m after turning round, not later than 50.
    expect(h.first.sec, inInclusiveRange(28 + 28, 28 + 37));
  });

  test('wrong way repeats after 100 m, not every second', () {
    final h = walk(trail, steps([(200, 0), (590, 0)]));
    expect(h.length, inInclusiveRange(3, 4));
  });

  test('same walk is the right way toward the end', () {
    expect(walk(trail, steps([(200, 0), (590, 0)]), towardStart: false),
        isEmpty);
  });

  group('zigzag path up a slope, 12 m apart', () {
    final zigzag = steps([
      for (var i = 0; i < 6; i++) ...[
        (i * 12.0, i.isEven ? 0.0 : 120.0),
        (i * 12.0, i.isEven ? 120.0 : 0.0),
      ]
    ]);
    test('walking it back says nothing', () {
      final back = zigzag.reversed.toList();
      final path = [
        for (var i = 0; i < back.length; i++)
          TrackPoint(
              lat: back[i].lat,
              lon: back[i].lon,
              accuracyM: 4,
              time: t0.add(Duration(seconds: i)))
      ];
      expect(walk(zigzag, path), isEmpty);
    });
  });

  test('out and back: going down the shorter way is not the wrong way', () {
    // Recorded 500 m up and 200 m back down, then straight on down.
    final t = steps([(0, 0), (500, 0), (300, 5)]);
    expect(kinds(walk(t, steps([(300, 5), (20, 2)]))),
        isNot(contains(TrailWarning.wrongWay)));
  });

  test('two parts of the trail slipping in and out of reach', () {
    // Out and back about 15 m apart, GPS wobbling 4 m sideways.
    final t = steps([(0, 0), (500, 0), (500, 16), (250, 16)]);
    List<TrackPoint> wobble(List<TrackPoint> p) => [
          for (var i = 0; i < p.length; i++)
            TrackPoint(
                lat: p[i].lat,
                lon: p[i].lon + (i % 14 < 7 ? 4 : -4) * mLon,
                accuracyM: 4,
                time: p[i].time)
        ];
    // Down the recorded way back: nearer to the start by the first part.
    expect(walk(t, wobble(steps([(250, 16), (30, 14)]))), isEmpty);
    // Up again on the first part: away from the start.
    expect(kinds(walk(t, wobble(steps([(200, 0), (330, 0)])))),
        contains(TrailWarning.wrongWay));
  });

  test('17 m off after a nudge does not stay "off trail"', () {
    final h = walk(trail,
        steps([(600, 0), (560, 0), (560, 24), (550, 24), (550, 17), (300, 17)]));
    expect(kinds(h), [TrailWarning.drifting, TrailWarning.backOnTrail]);
  });

  test('hovering around 20 m does not buzz all the time', () {
    final h = walk(
        trail,
        steps([
          (600, 0),
          for (var n = 580; n > 100; n -= 60) ...[
            (n.toDouble(), 24.0),
            (n - 30.0, 17.0),
          ],
        ]));
    final minutes = 600 / 1.4 / 60;
    expect(h.where((x) => x.warning == TrailWarning.drifting).length,
        lessThanOrEqualTo(minutes.ceil()));
  });

  test('still walking to a saved trail: no warnings before you reach it', () {
    expect(walk(trail, steps([(600, 300), (600, 0), (500, 0)])), isEmpty);
  });

  test('already 40 m off when guiding starts: warns', () {
    expect(walk(trail, steps([(500, 40), (480, 45)])), isNotEmpty);
  });

  // Private walks, only on Erik's PC.
  final logs = Directory('test/real_logs');
  group('real walks', skip: logs.existsSync() ? false : 'no local logs', () {
    List<TrackPoint> load(String path) => [
          for (final l in File(path).readAsLinesSync())
            if (l.contains('"lat"') && !l.contains('"pre"') && !l.contains('"start"'))
              TrackPoint.fromJson(jsonDecode(l) as Map<String, Object?>)
        ];
    List<TrackPoint> reversed(List<TrackPoint> raw) => [
          for (final p in raw.reversed)
            TrackPoint(
                lat: p.lat,
                lon: p.lon,
                accuracyM: p.accuracyM,
                time: t0.add(raw.last.time.difference(p.time)))
        ];
    final sessions = logs.existsSync()
        ? [
            for (final f in logs.listSync(recursive: true).whereType<File>())
              if (f.uri.pathSegments.last.startsWith('session_') &&
                  f.lengthSync() > 10000)
                f.path.replaceAll('\\', '/')
          ]
        : <String>[];
    for (final s in sessions) {
      test('${s.split('/').last} walked back', () {
        final h = walk(
            load(s), reversed(load(s.replaceFirst('/session_', '/raw_'))));
        printOnFailure('$h');
        expect(h, isEmpty);
      });
    }
  });
}
