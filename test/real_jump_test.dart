import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/jump_check.dart';
import 'package:backtrack/services/chip_gps.dart';
import 'package:backtrack/services/guide_alerts.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keeps nothing: the walks are long.
class _NoDisk extends TrackStore {
  _NoDisk() : super(Directory.systemTemp);
  @override
  Future<void> startSession(DateTime start,
      {Map<String, Object?>? meta,
      List<TrackPoint> prelude = const []}) async {}
  @override
  Future<void> appendRaw(TrackPoint p) async {}
}

class _Alerts implements GuideAlerts {
  _Alerts(this.seconds);
  final int Function() seconds;
  final told = <(String, int)>[];
  @override
  Future<void> tell(GuideSignal signal,
      {double? awayM,
      String? toward,
      required bool towardStart,
      bool gpsOff = false,
      bool ring = false}) async {
    told.add((signal.name, seconds()));
  }

  @override
  Future<void> quiet() async {}
  @override
  set onNoticed(void Function(String how) f) {}
  @override
  Future<void> clear() async {}
}

/// Every real walk once more through the app's own recording and guiding, with
/// and without the jump check and the wider limit beside streets. The logs stay on this PC.
void main() {
  final root = Directory('test/real_logs');
  final files = <String, File>{};
  if (root.existsSync()) {
    for (final f in root.listSync(recursive: true).whereType<File>()) {
      if (f.path.endsWith('.jsonl')) files.putIfAbsent(f.uri.pathSegments.last, () => f);
    }
  }
  List<Map<String, Object?>> read(String name) => [
        for (final l in files[name]!.readAsLinesSync())
          if (l.trim().isNotEmpty) (jsonDecode(l) as Map).cast<String, Object?>()
      ];
  List<TrackPoint> fixes(String name) => [
        for (final l in read(name))
          if (l.containsKey('lat')) TrackPoint.fromJson(l)
      ];

  Future<(List<TrackPoint>, List<(String, int)>)> walk(
      String raw, int? turnAt, {required bool check, bool street = true}) async {
    var clock = DateTime.utc(2026);
    final gps = StreamController<TrackPoint>.broadcast(sync: true);
    final chipIn = StreamController<Object?>.broadcast(sync: true);
    final alerts = _Alerts(() =>
        (clock.millisecondsSinceEpoch - (turnAt ?? 0)) ~/ 1000);
    final chip = ChipGps(events: () => chipIn.stream, now: () => clock)
      ..run(true);
    final r = Recorder(
        store: _NoDisk(),
        onStreet: () => street && chip.onStreet,
        positions: () => gps.stream,
        now: () => clock,
        jumps: JumpCheck(
            maxHold: check ? const Duration(seconds: 50) : Duration.zero));
    await r.start();
    final t = TrailFollower(
        positions: () => gps.stream,
        now: () => clock,
        alerts: alerts,
        chip: () => chip.me);
    final chipName = raw.replaceFirst('raw_', 'chip_');
    final chips = files.containsKey(chipName) ? read(chipName) : const [];
    var c = 0;
    var turned = false;
    for (final p in fixes(raw)) {
      final ms = p.time.millisecondsSinceEpoch;
      if (!turned && turnAt != null && ms >= turnAt) {
        turned = true;
        r.turnTo(back: true);
        await t.start(trail: r.home.line, title: 'x');
      }
      while (c < chips.length && (chips[c]['at'] as int) <= ms) {
        chipIn.add(chips[c++]);
      }
      clock = p.time;
      gps.add(p);
    }
    await r.stop();
    await t.stop();
    return (r.points, alerts.told);
  }

  for (final name in files.keys.toList()..sort()) {
    if (!name.startsWith('raw_') || fixes(name).length < 200) continue;
    test(name, () async {
      final all = fixes(name);
      final from = all.first.time.millisecondsSinceEpoch;
      final to = all.last.time.millisecondsSinceEpoch;
      // Where Take me back was pressed on this walk.
      int? turnAt;
      for (final f in files.keys.where((n) => n.startsWith('follow_'))) {
        final ms = [for (final l in read(f)) if (l['lat'] != null) l['t']];
        if (ms.isEmpty) continue;
        final at = ms.first as int;
        if (at > from + 60000 && at < to && (turnAt == null || at < turnAt)) {
          turnAt = at;
        }
      }
      final (before, toldBefore) = await walk(name, turnAt, check: false);
      final (_, toldNarrow) =
          await walk(name, turnAt, check: true, street: false);
      final (after, toldAfter) = await walk(name, turnAt, check: true);
      // ignore: avoid_print
      print('$name points ${before.length} -> ${after.length}, metres '
          '${trailDistance(before).round()} -> ${trailDistance(after).round()}'
          '\n  before $toldBefore\n  narrow $toldNarrow\n  after  $toldAfter'
          '\n  street ${after.where((p) => p.street).length}');

      // The start of every spell off the trail is told, and never later.
      List<int> first(List<(String, int)> told) => [
            for (var i = 0; i < told.length; i++)
              if (told[i].$1 == 'offTrail' &&
                  (i == 0 || told[i - 1].$1 != 'offTrail'))
                told[i].$2
          ];
      final a = first(toldBefore), b = first(toldNarrow);
      // Beside streets a real departure is told just as soon.
      if (name != 'raw_20270102_144213.jsonl') {
        expect([for (final w in toldAfter) if (w.$1 == 'drifting') w.$2],
            [for (final w in toldNarrow) if (w.$1 == 'drifting') w.$2]);
      }
      for (final s in a) {
        expect(b.any((x) => x <= s && x > s - 60), isTrue,
            reason: 'off trail told at $s s, now $b');
      }
      // Without a chip log nothing says street: the same warnings as before.
      if (!files.containsKey(name.replaceFirst('raw_', 'chip_'))) {
        expect(toldAfter, toldNarrow);
      }
      if (name == 'raw_20270102_144213.jsonl') {
        // Never left the trail: the trail itself had strayed.
        final off = {'drifting', 'offTrail'};
        expect(toldNarrow.where((w) => off.contains(w.$1)), isNotEmpty);
        expect(toldAfter.where((w) => off.contains(w.$1)), isEmpty);
      }
      if (name == 'raw_20270102_120311.jsonl') {
        // The way back passed the same place 14 minutes later, undisturbed.
        int s(TrackPoint p) => p.time.millisecondsSinceEpoch ~/ 1000 - from ~/ 1000;
        final way = [for (final p in all) if (s(p) >= 1190 && s(p) <= 1330) p];
        for (final p in after.where((p) => s(p) >= 375 && s(p) <= 490)) {
          expect(way.map((q) => distanceBetween(p, q)).reduce(math.min),
              lessThan(20)); // 27 m in 0.12.0
        }
      }
      expect(maxGap(after), lessThan(maxGap(before) + 25));
    });
  }
}
