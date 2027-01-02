import 'dart:async';
import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/gps_gate.dart';
import 'package:backtrack/core/kalman.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:flutter_test/flutter_test.dart';

TrackPoint p(double lat, {double acc = 5, int sec = 0}) => TrackPoint(
      lat: lat,
      lon: 23.73,
      accuracyM: acc,
      time: DateTime.utc(2026, 1, 1).add(Duration(seconds: sec)),
    );

void main() {
  late Directory dir;
  late StreamController<TrackPoint> gps;
  late Recorder rec;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('bt_rec');
    gps = StreamController<TrackPoint>.broadcast();
    rec = Recorder(
      store: TrackStore(dir),
      positions: () => gps.stream,
      // pass-through: these tests check the pipeline, not smoothing
      smoother: PositionSmoother(processNoiseMps: 1e6),
      warmup: GpsWarmup(requiredFixes: 1, maxAccuracyM: 25),
      now: () => DateTime.utc(2026, 1, 1),
    );
  });
  tearDown(() async {
    await rec.idle();
    rec.dispose();
    await gps.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> pump() async {
    await Future<void>.delayed(Duration.zero);
    await rec.idle();
  }

  TrackPoint at(double lat, int sec, {double v = 0}) => TrackPoint(
      lat: lat,
      lon: 23.73,
      accuracyM: 3,
      speedMps: v,
      headingDeg: v == 0 ? 0 : 360,
      time: DateTime.utc(2026, 1, 1).add(Duration(seconds: sec)));

  /// Walks 10 s north, stands still, and the GPS lands 30 m away for 20 s.
  Future<void> strayed() async {
    await rec.start();
    for (var s = 0; s < 10; s++) {
      gps.add(at(37.98 + s * 0.00001, s, v: 1.1));
    }
    for (var s = 10; s < 30; s++) {
      gps.add(at(37.98036, s, v: s < 20 ? 0 : 0.6));
    }
    await pump();
  }

  test('a GPS stray between houses is not drawn', () async {
    await strayed();
    for (var s = 30; s < 45; s++) {
      gps.add(at(37.98009 + (s - 29) * 0.00001, s, v: 1.1));
    }
    await pump();
    expect(rec.points.map((p) => p.lat), everyElement(lessThan(37.98026)));
    expect(rec.points.last.lat, greaterThan(37.98018));
    expect(rec.distanceM, lessThan(30));
  });

  test('during a stray you are shown where you were, not as sure', () async {
    await strayed();
    expect(rec.latest!.lat, lessThan(37.9802));
    expect(rec.lastAccuracyM, greaterThan(10));
  });

  test('Take me back and Stop do not wait: what is held is recorded', () async {
    await strayed();
    final before = rec.points.length;
    rec.turnTo(back: true);
    expect(rec.points.length, greaterThan(before));
    await rec.stop();
    final stored = await TrackStore(dir).loadLatest();
    expect(stored!.points.length, rec.points.length);
  });

  test('a jump while standing is no walking, a fast ride without speed is',
      () async {
    await rec.start();
    for (var s = 0; s < 20; s++) {
      gps.add(at(37.98 + (s < 10 ? 0 : 0.0002), s));
    }
    await pump();
    expect(rec.moving, isFalse);
    for (var s = 20; s < 90; s++) {
      gps.add(at(37.9802 + (s - 19) * 0.00005, s)); // 5.5 m/s, speed 0
    }
    await pump();
    expect(rec.moving, isTrue);
    expect(rec.points.last.lat, greaterThan(37.983));
  });

  test('stop keeps the last metres walked (closes the loop)', () async {
    await rec.start();
    gps.add(p(37.98000, sec: 0));
    gps.add(p(37.98003, sec: 3)); // ~3.3 m: under 5 m spacing, not saved
    await pump();
    expect(rec.points.length, 1);
    await rec.stop();
    expect(rec.points.length, 2);
    expect(rec.points.last.lat, 37.98003);
    expect(rec.distanceM, closeTo(3.3, 0.2));
    final stored = await TrackStore(dir).loadLatest();
    expect(stored!.points.length, 2);
  });

  test('stop does not add a point when nothing moved', () async {
    await rec.start();
    gps.add(p(37.98000, sec: 0));
    await pump();
    await rec.stop();
    expect(rec.points.length, 1);
  });

  test('weak signal (+-12 m under trees) still starts after ~30 s', () async {
    final weak = Recorder(
      store: TrackStore(dir),
      positions: () => gps.stream,
      now: () => DateTime.utc(2026, 1, 1),
    ); // default (strict) warm-up
    await weak.start();
    for (var s = 0; s < 45; s++) {
      gps.add(p(37.98, acc: 12, sec: s));
    }
    await Future<void>.delayed(Duration.zero);
    await weak.idle();
    expect(weak.state, RecState.recording);
    expect(weak.points.length, 1);
    expect(weak.points.first.time.difference(DateTime.utc(2026, 1, 1)).inSeconds,
        inInclusiveRange(29, 32));
    weak.dispose();
  });

  test('gpsReady start skips the warm-up wait and logs prelude', () async {
    final strict = Recorder(
      store: TrackStore(dir),
      positions: () => gps.stream,
      now: () => DateTime.utc(2026, 1, 1),
    );
    await strict.start(gpsReady: true, prelude: [p(37.97, sec: -5)]);
    gps.add(p(37.98, sec: 0));
    await Future<void>.delayed(Duration.zero);
    await strict.idle();
    expect(strict.state, RecState.recording);
    expect(strict.points.length, 1);
    final raw = dir
        .listSync()
        .whereType<File>()
        .firstWhere((f) => f.path.contains('raw_'))
        .readAsLinesSync();
    expect(raw[0], contains('meta'));
    expect(raw[1], startsWith('{"pre":'));
    strict.dispose();
  });

  test('starts idle', () {
    expect(rec.state, RecState.idle);
    expect(rec.points, isEmpty);
  });

  test('waits for a good fix before recording', () async {
    await rec.start();
    expect(rec.state, RecState.waitingForFix);
    gps.add(p(37.98, acc: 80));
    await pump();
    expect(rec.state, RecState.waitingForFix);
    expect(rec.lastAccuracyM, 80);
    gps.add(p(37.98, acc: 8, sec: 2));
    await pump();
    expect(rec.state, RecState.recording);
    expect(rec.points.length, 1);
  });

  test('records filtered points and persists them', () async {
    await rec.start();
    gps.add(p(37.980, sec: 0));
    gps.add(p(37.990, sec: 1)); // spike, dropped
    gps.add(p(37.9805, sec: 20));
    await pump();
    expect(rec.points.length, 2);
    expect(rec.distanceM, closeTo(55.6, 1));

    final stored = await TrackStore(dir).loadLatest();
    expect(stored!.points.length, 2);
  });

  test('stop finishes the session and ignores later fixes', () async {
    await rec.start();
    gps.add(p(37.980));
    await pump();
    await rec.stop();
    gps.add(p(37.9801, sec: 10));
    await pump();
    expect(rec.state, RecState.stopped);
    expect(rec.points.length, 1);
    expect((await TrackStore(dir).loadLatest())!.finished, isTrue);
  });

  test('restore reloads an unfinished session and keeps recording', () async {
    await rec.start();
    gps.add(p(37.980));
    await pump();
    // app killed: new recorder on same storage
    final rec2 = Recorder(
      store: TrackStore(dir),
      positions: () => gps.stream,
      // pass-through: these tests check the pipeline, not smoothing
      smoother: PositionSmoother(processNoiseMps: 1e6),
      warmup: GpsWarmup(requiredFixes: 1, maxAccuracyM: 25),
      now: () => DateTime.utc(2026, 1, 1),
    );
    final resumed = await rec2.restore();
    expect(resumed, isTrue);
    expect(rec2.state, RecState.recording);
    expect(rec2.points.length, 1);
    gps.add(p(37.9802, sec: 30));
    await pump();
    await rec2.idle();
    expect(rec2.points.length, 2);
    rec2.dispose();
  });

  test('restore shows a finished session as stopped', () async {
    await rec.start();
    gps.add(p(37.980));
    await pump();
    await rec.stop();
    final rec2 = Recorder(
      store: TrackStore(dir),
      positions: () => gps.stream,
      // pass-through: these tests check the pipeline, not smoothing
      smoother: PositionSmoother(processNoiseMps: 1e6),
      warmup: GpsWarmup(requiredFixes: 1, maxAccuracyM: 25),
      now: () => DateTime.utc(2026, 1, 1),
    );
    expect(await rec2.restore(), isFalse);
    expect(rec2.state, RecState.stopped);
    expect(rec2.points.length, 1);
    rec2.dispose();
  });

  test('the start follows the settling GPS until you walk off', () async {
    final dir = Directory.systemTemp.createTempSync('bt_start');
    addTearDown(() => dir.deleteSync(recursive: true));
    final gps = StreamController<TrackPoint>.broadcast(sync: true);
    final rec =
        Recorder(store: TrackStore(dir), positions: () => gps.stream);
    TrackPoint at(int s, double north, double speed) => TrackPoint(
        lat: 38 + north / 111195,
        lon: 23,
        accuracyM: 3,
        speedMps: speed,
        time: DateTime.utc(2026).add(Duration(seconds: s)));
    await rec.start(gpsReady: true);
    for (var s = 0; s <= 12; s++) {
      gps.add(at(s, s * 0.6, 0)); // standing, position creeps 7 m
    }
    expect(rec.points.length, 1);
    double north(TrackPoint p) => (p.lat - 38) * 111195;
    expect(north(rec.points.first), greaterThan(5.5));
    for (var s = 13; s <= 30; s++) {
      gps.add(at(s, 7 + (s - 12) * 1.3, 1.3));
    }
    final start = rec.points.first;
    expect(rec.points.length, greaterThan(3));
    for (var s = 31; s <= 40; s++) {
      gps.add(at(s, 25, 0)); // a stop later on moves nothing
    }
    expect(rec.points.first, same(start));
    await rec.idle();
    final stored = (await TrackStore(dir).loadLatest())!.points;
    expect(stored.length, rec.points.length);
    expect(stored.first.lat, start.lat);
    await rec.stop();
    await gps.close();
  });

  test('the start stays put after a restart and when you creep away', () async {
    final dir = Directory.systemTemp.createTempSync('bt_start2');
    addTearDown(() => dir.deleteSync(recursive: true));
    TrackPoint at(int s, double north) => TrackPoint(
        lat: 38 + north / 111195,
        lon: 23,
        accuracyM: 3,
        speedMps: 0,
        time: DateTime.utc(2026).add(Duration(seconds: s)));
    double north(TrackPoint p) => (p.lat - 38) * 111195;
    final gps = StreamController<TrackPoint>.broadcast(sync: true);
    final a = Recorder(store: TrackStore(dir), positions: () => gps.stream);
    await a.start(gpsReady: true);
    for (var s = 0; s <= 60; s++) {
      gps.add(at(s, s * 0.4)); // slow steps, "speed 0"
    }
    expect(north(a.points.first), closeTo(0, 0.1));
    await a.idle();
    await a.pauseGps();

    final b = Recorder(store: TrackStore(dir), positions: () => gps.stream);
    expect(await b.restore(), isTrue);
    for (var s = 400; s <= 420; s++) {
      gps.add(at(s, 500));
    }
    await b.idle();
    expect(north(b.points.first), closeTo(0, 0.1));
    expect(north((await TrackStore(dir).loadLatest())!.points.first),
        closeTo(0, 0.1));
    await b.stop();
    await gps.close();
  });
}
