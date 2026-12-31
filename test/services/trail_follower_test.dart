import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/trail_guide.dart';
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
  bool ringing = false;
  int rings = 0;
  void Function(String how)? notice;
  @override
  Future<void> tell(GuideSignal signal,
      {double? awayM,
      String? toward,
      required bool towardStart,
      bool gpsOff = false,
      bool ring = false}) async {
    heard.add(signal);
    if (ring) rings++;
    ringing = ring;
    this.gpsOff = gpsOff;
    if (fail) throw StateError('no vibrator');
  }

  @override
  Future<void> quiet() async => ringing = false;

  @override
  set onNoticed(void Function(String how) f) => notice = f;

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

  group('the alarm rings until it is noticed:', () {
    late _PhoneGps gps;
    late _Alerts alerts;
    late TrailFollower f;
    late int s;
    late bool inFront;

    /// One reading a second, [e] metres off the trail.
    void walk(Iterable<num> es) {
      for (final e in es) {
        s++;
        gps.fix(at(300, e.toDouble(), s), locked: true);
      }
    }

    Iterable<int> steps(int from, int to) =>
        [for (var i = from; from < to ? i <= to : i >= to; i += (to - from).sign) i];

    setUp(() async {
      gps = _PhoneGps();
      alerts = _Alerts();
      s = 0;
      inFront = false;
      f = TrailFollower(
          positions: () => gps.positions(background: true),
          alerts: alerts,
          inFront: () => inFront,
          now: () => t0.add(Duration(seconds: s)));
      await f.start(trail: trail, title: 'x');
    });
    tearDown(() => f.stop());

    test('the first nudge does not ring, off trail does and goes on', () {
      walk(steps(0, 28));
      expect(alerts.heard.last, GuideSignal.drifting);
      expect(alerts.ringing, isFalse);
      walk(steps(29, 40));
      expect(alerts.heard.last, GuideSignal.offTrail);
      expect(alerts.ringing, isTrue);
      walk(List.filled(300, 60));
      expect(alerts.ringing, isTrue);
    });

    test('Silence: quiet for a minute, then again if still off', () {
      walk(steps(0, 40));
      alerts.ringing = false; // the phone ends it by itself
      alerts.notice!('silence');
      walk(List.filled(50, 60));
      expect(alerts.ringing, isFalse);
      walk(List.filled(30, 60));
      expect(alerts.ringing, isTrue);
    });

    test('walking back ends it; turning away again starts it again', () {
      walk([...steps(0, 60), ...steps(59, 45)]);
      expect(alerts.ringing, isFalse);
      walk([...steps(46, 60), ...List.filled(20, 60)]);
      expect(alerts.ringing, isTrue);
    });

    test('one GPS jump towards the trail does not end it', () {
      walk([...steps(0, 45), ...List.filled(8, 45), 25, 45, 45]);
      expect(alerts.ringing, isTrue);
    });

    test('back on the trail, stopping or turning the goal round ends it',
        () async {
      walk([...steps(0, 40), ...steps(39, 5)]);
      expect(alerts.heard.last, GuideSignal.backOnTrail);
      expect(alerts.ringing, isFalse);

      walk(steps(6, 45));
      expect(alerts.ringing, isTrue);
      f.setTowardStart(false);
      expect(alerts.ringing, isFalse);

      walk(List.filled(20, 45));
      expect(alerts.ringing, isTrue);
      await f.stop();
      expect(alerts.ringing, isFalse);
    });

    test('app open on the screen: warns, does not ring; locked again: rings',
        () {
      inFront = true;
      walk(steps(0, 45));
      expect(alerts.heard.last, GuideSignal.offTrail);
      expect(alerts.rings, 0);
      inFront = false;
      walk(List.filled(20, 45));
      expect(alerts.ringing, isTrue);
    });

    test('no GPS rings, and ends when GPS is back', () {
      gps.switchOff();
      expect(alerts.heard.last, GuideSignal.gpsLost);
      expect(alerts.ringing, isTrue);
      walk([0]);
      expect(alerts.heard.last, GuideSignal.gpsBack);
      expect(alerts.ringing, isFalse);
    });

    test('wrong way rings until you turn round', () {
      for (var n = 200; n <= 260; n++) {
        s++;
        gps.fix(at(n.toDouble(), 0, s));
      }
      expect(alerts.heard.last, GuideSignal.wrongWay);
      expect(alerts.ringing, isTrue);
      for (var n = 259; n >= 200; n--) {
        s++;
        gps.fix(at(n.toDouble(), 0, s));
      }
      expect(alerts.ringing, isFalse);
    });

    /// Along the trail, [e] metres beside it.
    void along(int from, int to, [double e = 0]) {
      for (final n in steps(from, to)) {
        s++;
        gps.fix(at(n.toDouble(), e, s), locked: true);
      }
    }

    test('wrong way keeps ringing while hovering beside the trail', () {
      along(60, 120);
      expect(alerts.ringing, isTrue);
      along(121, 150, 25); // a first nudge would come here
      expect(alerts.ringing, isTrue);
      along(151, 170);
      along(171, 190, 25); // and a silent one here
      expect(alerts.ringing, isTrue);
      expect(alerts.heard.last, GuideSignal.wrongWay);
    });

    test('wrong way, Silence: rings again when walking on, not standing', () {
      along(60, 115);
      expect(alerts.ringing, isTrue);
      alerts.ringing = false;
      alerts.notice!('silence');
      for (var i = 0; i < 90; i++) {
        along(115, 116);
      }
      expect(alerts.ringing, isFalse);
      along(117, 140);
      expect(alerts.ringing, isTrue);
    });

    test('wrong way seen on the screen, then locked: rings', () {
      inFront = true;
      along(60, 115);
      expect(alerts.heard.last, GuideSignal.wrongWay);
      expect(alerts.rings, 0);
      inFront = false;
      along(116, 180);
      expect(alerts.ringing, isTrue);
    });

    test('wrong way comes back after GPS was lost', () {
      along(60, 115);
      gps.switchOff();
      along(116, 117);
      expect(alerts.heard.last, GuideSignal.gpsBack);
      along(118, 190);
      expect(alerts.heard.last, GuideSignal.wrongWay);
      expect(alerts.ringing, isTrue);
    });

    test('off trail: a worse GPS reading does not end it', () {
      walk(steps(0, 34));
      expect(alerts.ringing, isTrue);
      for (var i = 0; i < 40; i++) {
        s++;
        final p = at(300, 34, s);
        gps.fix(TrackPoint(
            lat: p.lat, lon: p.lon, accuracyM: 25, time: p.time));
      }
      expect(alerts.heard, isNot(contains(GuideSignal.backOnTrail)));
      expect(alerts.ringing, isTrue);
    });

    test('noticing nothing changes nothing', () {
      alerts.notice!('unlock');
      walk(steps(0, 40));
      expect(alerts.ringing, isTrue);
    });
  });

  test('ringing and noticing go through to the phone', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final calls = <MethodCall>[];
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const guide = MethodChannel('backtrack/guide_alerts');
    m.setMockMethodCallHandler(guide, (c) async {
      calls.add(c);
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(guide, null));
    final how = <String>[];
    final a = PhoneGuideAlerts()..onNoticed = how.add;
    await a.tell(GuideSignal.offTrail, towardStart: true, ring: true);
    expect(calls.single.method, 'ring');
    expect((calls.single.arguments as Map)['buzz'],
        guideBuzz(GuideSignal.offTrail));
    await m.handlePlatformMessage(
        guide.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('noticed', 'silence')),
        (_) {});
    expect(how, ['silence']);
    await a.quiet();
    expect(calls.last.method, 'quiet');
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

  test('walking the right way beside the trail: never told to go back',
      () async {
    final gps = _PhoneGps();
    final f = TrailFollower(positions: () => gps.positions(background: true));
    await f.start(trail: trail, title: 'x'); // towards the start: south
    for (var s = 0; s <= 200; s++) {
      gps.fix(at(300 - s * 1.3, s < 20 ? s * 0.9 : 18, s));
      if (s < 1) continue;
      expect(f.goingBackSteps, isFalse);
      expect(bearingDeg(f.me!, f.aim!), inInclusiveRange(175, 262));
    }
    await f.stop();
  });

  test('off trail: back along the own steps; the message says where it lies',
      () async {
    final gps = _PhoneGps();
    final f = TrailFollower(positions: () => gps.positions(background: true));
    await f.start(trail: trail, title: 'x');
    var s = 0;
    for (var e = 0.0; e <= 50; e += 1.4) {
      gps.fix(at(150, e, s++));
    }
    for (var n = 150.0; n <= 200; n += 1.4) {
      gps.fix(at(n, 50, s++));
    }
    expect(f.goingBackSteps, isTrue);
    expect(bearingDeg(f.me!, f.aim!), closeTo(180, 15));
    await f.stop();
  });

  test('a broken compass value does not stop the warnings', () async {
    final gps = _PhoneGps();
    final alerts = _Alerts();
    final f = TrailFollower(
        positions: () => gps.positions(background: true),
        alerts: alerts,
        phoneDirection: () => {'deg': double.nan, 'err': double.infinity});
    await f.start(trail: trail, title: 'x');
    for (var s = 0; s <= 40; s++) {
      gps.fix(at(300, s * 1.2, s));
    }
    expect(alerts.heard, contains(GuideSignal.offTrail));
    await f.stop();
  });
}
