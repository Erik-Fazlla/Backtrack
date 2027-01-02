import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/services/app_settings.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:backtrack/services/trail_voice.dart';
import 'package:flutter_test/flutter_test.dart';

class _Heard implements Speaker {
  final said = <String>[];
  @override
  Future<SpeakerState> prepare() async => SpeakerState.ready;
  @override
  Future<bool> say(String text) async {
    said.add(text);
    return true;
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> close() async {}
}

/// The real ways back of 2026-12-31 with the real map: what would have been
/// said, with the side the walker then really turned to. The logs stay here.
void main() {
  final map = File('maps/greece.pmtiles');
  for (final (path, turns) in const [
    ('phone_20261231d/follow_20261231_183305', ['right', 'left']),
    ('phone_20261231/sessions/follow_20261231_121457', ['left', 'right']),
  ]) {
    final f = File('test/real_logs/$path.jsonl');
    test('real way back: $path', () async {
      final lines = [
        for (final l in f.readAsLinesSync())
          if (l.trim().isNotEmpty) jsonDecode(l) as Map
      ];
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
      var clock = fixes.first.time;
      final gps = StreamController<TrackPoint>.broadcast(sync: true);
      final t = TrailFollower(positions: () => gps.stream, now: () => clock);
      final settings = AppSettings(File(
          '${Directory.systemTemp.createTempSync('bt_rv').path}/s.json'));
      await settings.setVoice(true);
      final heard = _Heard();
      final voice = TrailVoice(
          follower: t,
          settings: settings,
          speaker: heard,
          afterStartSound: Duration.zero,
          mapPath: () => map.path,
          now: () => clock);
      await t.start(trail: trail, title: 'x');
      while (heard.said.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final start = clock;
      final report = <String>[];
      for (final fix in fixes) {
        clock = fix.time;
        final n = heard.said.length;
        gps.add(fix);
        if (heard.said.length > n) {
          report.add('${clock.difference(start).inSeconds} s '
              '${t.sounding ? '(under the alarm) ' : ''}${heard.said.last}');
        }
      }
      // ignore: avoid_print
      print(report.join('\n'));
      final sides = [
        for (final s in heard.said)
          if (s.contains('the trail goes'))
            s.contains('left') ? 'left' : 'right'
      ];
      expect(sides, turns);
      voice.dispose();
      await t.stop();
    }, skip: f.existsSync() && map.existsSync() ? null : 'no local log or map');
  }
}
