import 'dart:async';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/trail_cues.dart';
import 'package:backtrack/services/app_settings.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:backtrack/services/trail_voice.dart';
import 'package:flutter_test/flutter_test.dart';

class _Speaker implements Speaker {
  SpeakerState state = SpeakerState.ready;
  bool broken = false;
  final said = <String>[];
  int closed = 0, stopped = 0;
  @override
  Future<SpeakerState> prepare() async =>
      broken ? throw StateError('no voice') : state;
  @override
  Future<bool> say(String text) async {
    said.add(text);
    if (broken) throw StateError('died');
    return true;
  }

  @override
  Future<void> stop() async => stopped++;
  @override
  Future<void> close() async => closed++;
}

void main() {
  final t0 = DateTime.utc(2027);
  TrackPoint at(double north, int s) => TrackPoint(
      lat: 38 + north / 111195,
      lon: 23.7,
      accuracyM: 4,
      speedMps: 1.2,
      time: t0.add(Duration(seconds: s)));
  final trail = [for (var i = 0; i <= 40; i++) at(i * 10.0, i)];

  late DateTime clock;
  late StreamController<TrackPoint> gps;
  late TrailFollower f;
  late AppSettings settings;
  late _Speaker speaker;
  late TrailVoice voice;
  var cueCalls = 0;

  setUp(() async {
    clock = t0;
    cueCalls = 0;
    gps = StreamController<TrackPoint>.broadcast(sync: true);
    f = TrailFollower(positions: () => gps.stream, now: () => clock);
    final dir = Directory.systemTemp.createTempSync('bt_voice');
    settings = AppSettings(File('${dir.path}/settings.json'));
    await settings.load();
    speaker = _Speaker();
    voice = TrailVoice(
      follower: f,
      settings: settings,
      speaker: speaker,
      afterStartSound: Duration.zero,
      now: () => clock,
      findCues: (way, map, toward) async {
        cueCalls++;
        return [
          TrailCue(
              atM: 200,
              angleDeg: -90,
              say: toward ? 'the trail goes left' : 'the trail goes right',
              place: at(200, 0)),
        ];
      },
    );
  });
  tearDown(() async {
    voice.dispose();
    await f.stop();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));
  Future<void> walk(double from, double to) async {
    final step = from < to ? 1.2 : -1.2;
    for (var m = from; (to - m) * step > 0; m += step) {
      clock = clock.add(const Duration(seconds: 1));
      gps.add(at(m, clock.difference(t0).inSeconds));
    }
    await settle();
  }

  test('off unless switched on', () async {
    await f.start(trail: trail, title: 'x');
    await settle();
    await walk(400, 100);
    expect(speaker.said, isEmpty);
    expect(cueCalls, 0);
  });

  test('speaks on the way, and at the start', () async {
    await settings.setVoice(true);
    await f.start(trail: trail, title: 'x');
    await settle();
    await walk(400, 0);
    expect(speaker.said, [
      'Spoken directions are on.',
      'In 30 metres, the trail goes left.',
      'You are back at the start.',
    ]);
    expect(f.arrived, isTrue);
  });

  test('switched on and off on the way', () async {
    await f.start(trail: trail, title: 'x');
    await walk(400, 300);
    await settings.setVoice(true);
    await settle();
    expect(speaker.said, ['Spoken directions are on.']);
    await settings.setVoice(false);
    await settle();
    expect(speaker.closed, 1);
    await walk(300, 100);
    expect(speaker.said, hasLength(1));
  });

  test('turning to the other end: the sides change', () async {
    await settings.setVoice(true);
    await f.start(trail: trail, title: 'x');
    await settle();
    await walk(400, 300);
    f.setTowardStart(false);
    await settle();
    await walk(100, 190);
    expect(speaker.said.last, 'In 30 metres, the trail goes right.');
    expect(speaker.said.where((s) => s.startsWith('Spoken')), hasLength(1));
  });

  test('a warning cuts off a sentence, and nothing is said under it', () async {
    await settings.setVoice(true);
    await f.start(trail: trail, title: 'x');
    await settle();
    await walk(400, 300);
    speaker.stopped = 0;
    for (var e = 0.0; e < 45; e += 1.2) {
      clock = clock.add(const Duration(seconds: 1));
      final said = speaker.said.length;
      final p = at(300, clock.difference(t0).inSeconds);
      gps.add(TrackPoint(
          lat: p.lat,
          lon: p.lon + e / 87622,
          accuracyM: 4,
          speedMps: 1.2,
          time: p.time));
      if (f.sounding) expect(speaker.said, hasLength(said));
    }
    expect(speaker.stopped, greaterThan(0));
  });

  test('no voice on the phone: says why, and guiding goes on', () async {
    speaker.state = SpeakerState.noVoice;
    await settings.setVoice(true);
    await f.start(trail: trail, title: 'x');
    await settle();
    expect(voice.problem, contains('without signal'));
    await walk(400, 0);
    expect(speaker.said, isEmpty);
    expect(f.arrived, isTrue);
  });

  test('a voice that breaks never reaches the guiding', () async {
    await settings.setVoice(true);
    speaker.broken = true;
    await f.start(trail: trail, title: 'x');
    await settle();
    expect(voice.problem, isNotNull);
    speaker.broken = false;
    await settings.setVoice(false);
    await settings.setVoice(true);
    await settle();
    expect(voice.problem, isNull);
    speaker.broken = true;
    await walk(400, 0);
    expect(f.arrived, isTrue);
  });
}
