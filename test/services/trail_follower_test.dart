import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/services/gps_monitor.dart';
import 'package:backtrack/services/guide_alerts.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Alerts implements GuideAlerts {
  final heard = <GuideSignal>[];
  bool fail = false;
  bool? gpsOff;
  int cleared = 0;
  @override
  Future<void> tell(GuideSignal signal,
      {double? awayM,
      String? toward,
      required bool towardStart,
      bool gpsOff = false}) async {
    heard.add(signal);
    this.gpsOff = gpsOff;
    if (fail) throw StateError('no vibrator');
  }

  @override
  Future<void> clear() async => cleared++;
}

/// Like geolocator: one stream for the app, the first listener decides
/// whether it survives the screen going off.
class _PhoneGps {
  StreamController<TrackPoint>? _c;
  bool background = false;
  int opened = 0;
  Stream<TrackPoint> positions({required bool background}) {
    if (_c == null) {
      this.background = background;
      opened++;
      _c = StreamController<TrackPoint>.broadcast(
          sync: true, onCancel: () => _c = null);
    }
    return _c!.stream;
  }

  bool get on => _c != null;
  void fix(TrackPoint p, {bool locked = false}) {
    if (locked && !background) return;
    _c?.add(p);
  }

  void switchOff() => _c?.addError(StateError('location off'));
}

void main() {
  final t0 = DateTime.utc(2026, 12, 30);
  const mLat = 1 / 111195.0;
  const mLon = 1 / (111195.0 * 0.7880107536067219);
  TrackPoint at(double n, double e, [int s = 0]) => TrackPoint(
      lat: 38 + n * mLat,
      lon: 23.7 + e * mLon,
      accuracyM: 4,
      time: t0.add(Duration(seconds: s)));
  final trail = [for (var n = 0; n <= 300; n += 10) at(n.toDouble(), 0, n)];

  test('phone locked right after Take me back: still warns', () async {
    // 2026-12-30: the GPS warm-up still held the one GPS stream, so guiding
    // got a stream that died with the screen.
    final gps = _PhoneGps();
    final alerts = _Alerts();
    late final GpsMonitor warmUp;
    final f = TrailFollower(
      positions: () => gps.positions(background: true),
      releaseGps: () => warmUp.stop(),
      alerts: alerts,
    );
    warmUp = GpsMonitor(
      positions: () =>
          f.active ? f.fixes : gps.positions(background: false),
      hasPermission: () async => true,
      serviceEnabled: () => const Stream<bool>.empty(),
    );
    await warmUp.start();
    expect(gps.background, isFalse);

    await f.start(trail: trail, title: 'Back to start');
    await warmUp.start(); // the indicator comes back while guiding
    expect(gps.background, isTrue);
    expect(gps.opened, 2);
    for (var s = 0; s <= 60; s++) {
      gps.fix(at(300, s.toDouble(), s), locked: true);
    }
    expect(alerts.heard, [
      GuideSignal.started,
      GuideSignal.drifting,
      GuideSignal.offTrail,
      GuideSignal.offTrail, // and again 15 s later
    ]);

    await f.stop();
    expect(gps.on, isFalse, reason: 'GPS must end with guiding');
    warmUp.dispose();
  });

  test('warm-up asked to stop while still starting stays stopped', () async {
    final permission = Completer<bool>();
    final gps = _PhoneGps();
    final m = GpsMonitor(
      positions: () => gps.positions(background: false),
      hasPermission: () => permission.future,
      serviceEnabled: () => const Stream<bool>.empty(),
    );
    final starting = m.start();
    await m.stop();
    permission.complete(true);
    await starting;
    expect(m.running, isFalse);
    expect(gps.on, isFalse);
  });

  test('arriving ends guiding and the GPS', () async {
    final gps = _PhoneGps();
    final alerts = _Alerts();
    final f = TrailFollower(
        positions: () => gps.positions(background: true), alerts: alerts);
    await f.start(trail: trail, title: 'x');
    for (var s = 0; s <= 300; s++) {
      gps.fix(at(300.0 - s, 0, s));
    }
    await Future<void>.delayed(Duration.zero);
    expect(alerts.heard, [GuideSignal.started, GuideSignal.arrived]);
    expect(f.active, isFalse);
    expect(f.arrived, isTrue);
    expect(gps.on, isFalse);
  });

  test('a loop that ends where it starts is not over at once', () async {
    final gps = _PhoneGps();
    final f =
        TrailFollower(positions: () => gps.positions(background: true));
    final loop = [
      for (var n = 0; n <= 100; n += 10) at(n.toDouble(), 0),
      for (var e = 10; e <= 100; e += 10) at(100, e.toDouble()),
      for (var n = 90; n >= 0; n -= 10) at(n.toDouble(), 100),
      for (var e = 90; e >= 5; e -= 10) at(0, e.toDouble()),
    ];
    await f.start(trail: loop, title: 'x', towardStart: false);
    for (var s = 0; s <= 90; s++) {
      gps.fix(at(s.toDouble(), 0, s));
    }
    expect(f.active, isTrue);
    expect(f.arrived, isFalse);
    await f.stop();
  });

  test('no GPS for a minute: says so once, and when it is back', () {
    fakeAsync((async) {
      final gps = _PhoneGps();
      final alerts = _Alerts();
      final f = TrailFollower(
          positions: () => gps.positions(background: true),
          alerts: alerts,
          now: () => t0.add(async.elapsed));
      f.start(trail: trail, title: 'x');
      async.flushMicrotasks();
      gps.fix(at(300, 0));
      async.elapse(const Duration(seconds: 50));
      expect(alerts.heard, [GuideSignal.started]);
      async.elapse(const Duration(minutes: 3));
      expect(alerts.heard, [GuideSignal.started, GuideSignal.gpsLost]);
      expect(f.gpsLost, isTrue);
      async.elapse(const Duration(minutes: 4));
      expect(alerts.heard.where((s) => s == GuideSignal.gpsLost).length, 2);
      gps.fix(at(290, 0, 470));
      expect(alerts.heard.last, GuideSignal.gpsBack);
      f.stop();
      async.flushMicrotasks();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('Location switched off: warns at once, restarts when reopened',
      () async {
    final gps = _PhoneGps();
    final alerts = _Alerts();
    final f = TrailFollower(
        positions: () => gps.positions(background: true), alerts: alerts);
    await f.start(trail: trail, title: 'x');
    gps.switchOff();
    expect(alerts.heard.last, GuideSignal.gpsLost);
    expect(alerts.gpsOff, isTrue);
    await restartGps(
        f, Recorder(store: TrackStore(Directory('')), positions: Stream.empty));
    expect(gps.opened, 2);
    gps.fix(at(300, 0));
    expect(f.gpsLost, isFalse);
    await f.stop();
  });

  test('Location off and on while recording AND guiding: both come back',
      () async {
    final dir = Directory.systemTemp.createTempSync('bt_both');
    addTearDown(() => dir.deleteSync(recursive: true));
    final gps = _PhoneGps();
    final rec = Recorder(
        store: TrackStore(dir),
        positions: () => gps.positions(background: true));
    final f =
        TrailFollower(positions: () => gps.positions(background: true));
    await rec.start(gpsReady: true);
    await f.start(trail: trail, title: 'x');
    expect(gps.opened, 1);
    gps.switchOff();
    await restartGps(f, rec);
    expect(gps.opened, 2, reason: 'the dead stream must not be reused');
    gps.fix(at(300, 0));
    expect(f.gpsLost, isFalse);
    expect(rec.latest, isNotNull);
    await f.stop();
    await rec.stop();
    expect(gps.on, isFalse);
  });

  test('back to the start of a loop, from its start: not over at once',
      () async {
    final gps = _PhoneGps();
    final f =
        TrailFollower(positions: () => gps.positions(background: true));
    final loop = [
      for (var n = 0; n <= 100; n += 10) at(n.toDouble(), 0),
      for (var e = 10; e <= 100; e += 10) at(100, e.toDouble()),
      for (var n = 90; n >= 0; n -= 10) at(n.toDouble(), 100),
      for (var e = 90; e >= 5; e -= 10) at(0, e.toDouble()),
    ];
    await f.start(trail: loop, title: 'x');
    gps.fix(at(0, 0));
    expect(f.arrived, isFalse);
    await f.stop();
  });

  test('a failing buzz does not stop guiding; everything is logged',
      () async {
    final dir = Directory.systemTemp.createTempSync('bt_follow');
    addTearDown(() => dir.deleteSync(recursive: true));
    final gps = _PhoneGps();
    final alerts = _Alerts()..fail = true;
    final f = TrailFollower(
        positions: () => gps.positions(background: true),
        alerts: alerts,
        logDir: dir);
    await f.start(trail: trail, title: 'x');
    for (var s = 0; s <= 60; s++) {
      gps.fix(at(300, s.toDouble(), s));
    }
    expect(f.offTrail, isTrue);
    await f.stop();
    await f.idle();
    final file = dir.listSync().single as File;
    expect(file.uri.pathSegments.last, startsWith('follow_'));
    final lines = [
      for (final l in file.readAsLinesSync())
        jsonDecode(l) as Map<String, Object?>
    ];
    expect((lines.first['trail'] as List).length, trail.length);
    expect(lines.where((l) => l['told'] == 'offTrail'), isNotEmpty);
    expect(lines.where((l) => l.containsKey('alertError')), isNotEmpty);
    expect(lines.where((l) => l.containsKey('off')).length, 61);
  });

  test('every warning sounds from the first time on', () {
    // 2026-12-31: a 5.6 s buzz in the pocket went unnoticed.
    for (final s in [
      GuideSignal.started,
      GuideSignal.drifting,
      GuideSignal.offTrail,
      GuideSignal.wrongWay,
      GuideSignal.gpsLost,
    ]) {
      expect(guideSound(s), greaterThan(0), reason: s.name);
    }
  });

  test('sound, buzz and message do not wait for each other', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final calls = <String>[];
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const guide = MethodChannel('backtrack/guide_alerts');
    m.setMockMethodCallHandler(guide, (c) async {
      calls.add(c.method);
      if (c.method == 'sound') throw PlatformException(code: 'no audio');
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(guide, null));
    await expectLater(
        PhoneGuideAlerts().tell(GuideSignal.offTrail, towardStart: true),
        throwsA(anything));
    expect(calls, ['sound', 'show']);
  });

  test('messages say where the trail is', () {
    expect(
        guideMessage(GuideSignal.offTrail,
            awayM: 33.6, toward: compassPoint(48), towardStart: true),
        ('Off trail, 34 m', 'The trail is to the north-east. Tap for the arrow.'));
    expect(compassPoint(359), 'north');
    expect(compassPoint(-90), 'west');
  });

  test('every warning feels different', () {
    final p = [
      GuideSignal.drifting,
      GuideSignal.offTrail,
      GuideSignal.wrongWay,
      GuideSignal.gpsLost,
      GuideSignal.backOnTrail,
      GuideSignal.arrived,
    ].map((s) => guideBuzz(s).join(',')).toSet();
    expect(p.length, 6);
  });
}
