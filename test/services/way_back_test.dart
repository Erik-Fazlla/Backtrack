import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:backtrack/app_services.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/gps_gate.dart';
import 'package:backtrack/core/route.dart';
import 'package:backtrack/services/guide_alerts.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Alerts implements GuideAlerts {
  final heard = <GuideSignal>[];
  @override
  Future<void> tell(GuideSignal signal,
          {double? awayM,
          String? toward,
          required bool towardStart,
          bool gpsOff = false,
          bool ring = false}) async =>
      heard.add(signal);
  @override
  Future<void> clear() async {}
  @override
  Future<void> quiet() async {}
  @override
  set onNoticed(void Function(String how) f) {}
}

/// Collects lines and writes the file once per walk: flushing every point to
/// a Windows disk takes far longer than the test itself.
class _Store extends TrackStore {
  _Store(super.dir);
  final _lines = StringBuffer();
  File? file;
  bool failTurn = false;

  @override
  Future<void> startSession(DateTime start,
      {Map<String, Object?>? meta,
      List<TrackPoint> prelude = const []}) async {
    await super.startSession(start, meta: meta, prelude: prelude);
    file = (await super.loadLatest())!.file;
  }

  @override
  void resume(File file) {
    this.file = file;
    super.resume(file);
  }

  @override
  Future<void> appendRaw(TrackPoint p) async {}
  @override
  Future<void> append(TrackPoint p) async =>
      _lines.writeln(jsonEncode(p.toJson()));

  void save() {
    file?.writeAsStringSync('$_lines', mode: FileMode.append);
    _lines.clear();
  }

  @override
  Future<void> appendTurn({required bool back}) {
    if (failTurn) throw const FileSystemException('disk full');
    save();
    return super.appendTurn(back: back);
  }

  @override
  Future<void> finish() {
    save();
    return super.finish();
  }
}

/// A phone: one GPS stream for the whole app.
class _Phone {
  _Phone(this.dir, this.repo) {
    boot();
  }
  final Directory dir;
  final JourneyRepo repo;
  StreamController<TrackPoint>? _gps;
  int opened = 0;
  final alerts = _Alerts();
  late Recorder rec;
  late AppServices app;
  var _s = 0;
  double accuracyM = 4, mps = 1.4;
  Duration later = Duration.zero;
  DateTime get now =>
      DateTime.utc(2026, 12, 30).add(Duration(seconds: _s)).add(later);
  var _at = (0.0, 0.0);

  Stream<TrackPoint> _positions() {
    if (_gps == null) {
      opened++;
      _gps = StreamController<TrackPoint>.broadcast(
          sync: true, onCancel: () => _gps = null);
    }
    return _gps!.stream;
  }

  bool get gpsOn => _gps != null;

  void boot() {
    rec = Recorder(
        store: _Store(dir),
        positions: _positions,
        now: () => now,
        warmup: GpsWarmup(requiredFixes: 1, maxAccuracyM: 25));
    app = AppServices(
        recorder: rec,
        repo: repo,
        follower: TrailFollower(positions: _positions, alerts: alerts));
  }

  /// The phone kills the app: nothing is closed properly.
  Future<void> killAndReopen() async {
    await rec.idle();
    (rec.store as _Store).save();
    app.follower.dispose();
    rec.dispose();
    _gps = null;
    boot();
    await rec.restore();
    await app.resumeGuiding();
  }

  static const _mLat = 1 / 111195.0;
  static final _mLon = _mLat / math.cos(38 * math.pi / 180);

  /// Walk in a straight line to (north, east) metres, one fix/s.
  Future<void> walkTo(double n, double e) async {
    final (n0, e0) = _at;
    final d = math.sqrt(math.pow(n - n0, 2) + math.pow(e - e0, 2));
    final steps = (d / mps).ceil();
    for (var i = 1; i <= steps; i++) {
      _gps?.add(TrackPoint(
          lat: 38 + (n0 + (n - n0) * i / steps) * _mLat,
          lon: 23 + (e0 + (e - e0) * i / steps) * _mLon,
          accuracyM: accuracyM,
          speedMps: mps,
          time: DateTime.utc(2026, 12, 30).add(Duration(seconds: _s++))));
    }
    _at = (n, e);
    await Future<void>.delayed(Duration.zero);
    await rec.idle();
  }

  Future<void> takeMeBack() async {
    rec.turnTo(back: true);
    await app.resumeGuiding();
  }

  /// Stop on the Record screen.
  Future<void> stop() async {
    await app.follower.stop();
    await rec.stop();
    await rec.idle();
  }

  /// Take me back or Continue after Stop.
  Future<void> resume({required bool back}) async {
    rec.resume(back: back);
    if (back) await app.resumeGuiding();
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await rec.idle();
    }
  }

  Iterable<GuideSignal> get warnings => alerts.heard.where((s) => const {
        GuideSignal.drifting,
        GuideSignal.offTrail,
        GuideSignal.wrongWay,
        GuideSignal.gpsLost,
      }.contains(s));
}

void main() {
  sqfliteFfiInit();
  late _Phone ph;
  late JourneyRepo repo;
  late Directory dir;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('bt_back');
    repo = await JourneyRepo.open(inMemoryDatabasePath,
        factory: databaseFactoryFfi);
    ph = _Phone(dir, repo);
    await ph.rec.start(gpsReady: true);
  });
  tearDown(() async {
    await ph.app.follower.stop();
    await ph.rec.stop();
    await repo.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold the session file; temp dir is harmless.
    }
  });

  for (final kill in [false, true]) {
    test('two peaks in one journey${kill ? ', app killed on every part' : ''}',
        () async {
      Future<void> maybeKill() async {
        if (kill) await ph.killAndReopen();
      }

      await ph.walkTo(300, 0);
      await maybeKill();
      await ph.walkTo(600, 0); // peak 1
      await ph.takeMeBack();
      expect(ph.app.guidingHome, isTrue);
      await ph.walkTo(400, 0);
      await maybeKill();
      expect(ph.app.guidingHome, isTrue);
      await ph.walkTo(250, 0);
      await ph.app.newDestination();
      expect(ph.app.follower.active, isFalse);
      expect(ph.rec.state, RecState.recording);
      expect(ph.gpsOn, isTrue);
      await ph.walkTo(250, 200);
      await maybeKill();
      expect(ph.app.guidingHome, isFalse);
      await ph.walkTo(250, 400); // peak 2
      await ph.takeMeBack();
      expect(ph.app.follower.remainingM ?? ph.rec.home.alongM,
          closeTo(650, 12));
      await ph.walkTo(250, 100);
      await maybeKill();
      await ph.walkTo(250, 0);
      await ph.walkTo(0, 0);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(ph.app.follower.arrived, isTrue);
      expect(ph.rec.state, RecState.stopped, reason: 'ends at the start');
      expect(ph.gpsOn, isFalse);
      expect(ph.rec.isBackAtStart, isTrue);
      expect(ph.warnings, isEmpty);
      expect(ph.rec.legs.map((l) => l.back), [false, true, false, true]);
      final p = ph.rec.points, l = ph.rec.legs;
      expect(legDistance(p, l, back: false), closeTo(1000, 25));
      expect(legDistance(p, l, back: true), closeTo(1000, 30));
      expect(ph.rec.distanceM, closeTo(2000, 40));
      expect(maxGap(p), lessThan(20));

      final stored = (await TrackStore(dir).loadLatest())!;
      expect(stored.finished, isTrue);
      expect(stored.legs, l);
      expect(stored.points.length, p.length);
    });
  }

  test('walking to the new destination does not warn; the way home does',
      () async {
    await ph.walkTo(400, 0);
    await ph.takeMeBack();
    await ph.walkTo(200, 0);
    await ph.app.newDestination();
    await ph.walkTo(200, 300);
    expect(ph.warnings, isEmpty);
    await ph.takeMeBack();
    await ph.walkTo(200, 150);
    await ph.walkTo(120, 150); // wrong turn
    expect(ph.warnings, contains(GuideSignal.offTrail));
  });

  test('New destination by accident: guided again as before', () async {
    await ph.walkTo(400, 0);
    await ph.takeMeBack();
    await ph.walkTo(300, 0);
    final home = ph.rec.home.line.length, legs = ph.rec.legs;
    await ph.app.newDestination();
    await ph.takeMeBack();
    expect(ph.app.guidingHome, isTrue);
    expect(ph.rec.legs, legs);
    expect(ph.rec.home.line.length, home);
    await ph.walkTo(200, 0);
    expect(ph.warnings, isEmpty);
    expect(ph.app.follower.remainingM, closeTo(200, 10));
  });

  test('pressed first, turned off later: led straight home', () async {
    await ph.walkTo(600, 0);
    await ph.takeMeBack();
    await ph.walkTo(450, 0);
    await ph.app.newDestination();
    await ph.walkTo(200, 0);
    await ph.walkTo(200, 300);
    await ph.takeMeBack();
    expect(ph.rec.home.alongM, closeTo(500, 15));
    await ph.walkTo(200, 0);
    await ph.walkTo(0, 0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ph.warnings, isEmpty);
    expect(ph.rec.state, RecState.stopped);
  });

  test('app reopened just before the start: still arrives', () async {
    await ph.walkTo(300, 0);
    await ph.takeMeBack();
    await ph.walkTo(28, 0);
    await ph.killAndReopen();
    expect(ph.app.guidingHome, isTrue);
    await ph.walkTo(0, 0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ph.rec.state, RecState.stopped);
  });

  test('guiding again half way: starts from where you are', () async {
    await ph.walkTo(400, 0);
    await ph.takeMeBack();
    await ph.walkTo(150, 0);
    expect(ph.rec.home.alongM, closeTo(150, 10));
  });

  test('following another trail does not end the recording', () async {
    await ph.walkTo(400, 0);
    final other = ph.rec.points.sublist(20);
    await ph.app.follower.start(trail: other, title: 'saved one');
    await ph.walkTo(90, 0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ph.app.follower.arrived, isTrue);
    expect(ph.rec.state, RecState.recording);
  });

  for (final kill in [false, true]) {
    test(
        'Stop and Save on peak 1, then peak 2: still one journey'
        '${kill ? ', app killed' : ''}', () async {
      await ph.walkTo(600, 0);
      await ph.stop();
      expect(ph.gpsOn, isFalse);
      final cat = (await repo.categories()).first.id;
      final id = await repo.save(
          name: 'Two peaks', categoryId: cat, points: ph.rec.points);
      ph.rec.markSaved(id, ph.rec.points.length);
      if (kill) await ph.killAndReopen();
      expect(ph.rec.canResume, isTrue);
      await ph.resume(back: true);
      if (kill) await ph.killAndReopen();
      expect(ph.app.guidingHome, isTrue);
      await ph.walkTo(250, 0);
      await ph.app.newDestination();
      await ph.walkTo(250, 400);
      await ph.takeMeBack();
      await ph.walkTo(250, 0);
      await ph.walkTo(0, 0);
      await ph.settle();
      expect(ph.app.follower.arrived, isTrue);
      expect(ph.rec.state, RecState.stopped);
      expect(ph.rec.canResume, isFalse, reason: 'the journey is over');
      expect(ph.warnings, isEmpty);
      expect(ph.rec.points.any((p) => p.gap), isFalse);
      expect(ph.rec.legs.map((l) => l.back), [false, true, false, true]);

      final all = await repo.list();
      expect(all.single.id, id);
      expect(all.single.name, 'Two peaks');
      expect(all.single.distanceM, closeTo(2000, 40));
      expect((await repo.points(id)).length, ph.rec.points.length);
      expect(await repo.legs(id), ph.rec.legs);
      expect(ph.rec.changedSinceSaved, isFalse);
    });
  }

  test('walked on while stopped: marked as not recorded, also after a kill',
      () async {
    await ph.walkTo(300, 0);
    await ph.stop();
    await ph.walkTo(300, 200); // nothing records this
    await ph.resume(back: false);
    await ph.killAndReopen();
    expect(ph.rec.state, RecState.recording);
    await ph.walkTo(600, 200);
    final p = ph.rec.points;
    expect(p.where((x) => x.gap).length, 1);
    expect(ph.rec.distanceM, closeTo(600, 25), reason: 'without the gap');
    expect(trailDistance(p), closeTo(ph.rec.distanceM, 1));
    expect(gapLines(p).single.map((x) => x.gap), [false, true]);
    await ph.takeMeBack();
    ph.alerts.heard.clear();
    await ph.walkTo(300, 200);
    expect(ph.warnings, isEmpty);
    // A bend in the part nobody recorded is no reason for an alarm.
    await ph.walkTo(370, 100);
    expect(ph.app.follower.unrecorded, isTrue);
    expect(ph.alerts.heard, [GuideSignal.unrecorded]);
    final aim = ph.app.follower.aim!;
    expect((aim.lat - 38) * 111195, closeTo(300, 12));
    expect((aim.lon - 23).abs() * 87000, lessThan(12));
    await ph.walkTo(300, 0);
    await ph.walkTo(200, 0);
    expect(ph.app.follower.unrecorded, isFalse);
    expect(ph.warnings, isEmpty);
    await ph.walkTo(200, 60); // on the recorded trail warnings are back
    expect(ph.warnings, contains(GuideSignal.offTrail));
  });

  test('a long unrecorded part (cable car) does not switch warnings off',
      () async {
    await ph.walkTo(300, 0);
    await ph.stop();
    await ph.walkTo(300, 3000);
    await ph.resume(back: false);
    await ph.walkTo(500, 3000);
    await ph.takeMeBack();
    await ph.walkTo(300, 3000);
    await ph.walkTo(300, 2500);
    expect(ph.warnings, isEmpty);
    await ph.walkTo(440, 2500);
    expect(ph.warnings, contains(GuideSignal.offTrail));
  });

  test('walking away from where the trail goes on: wrong way', () async {
    await ph.walkTo(300, 0);
    await ph.stop();
    await ph.walkTo(300, 1000);
    await ph.resume(back: false);
    await ph.walkTo(500, 1000);
    await ph.takeMeBack();
    await ph.walkTo(300, 1000);
    await ph.walkTo(300, 600);
    expect(ph.warnings, isEmpty);
    await ph.walkTo(300, 750);
    expect(ph.warnings, contains(GuideSignal.wrongWay));
  });

  test('lost, and passing an unrecorded part: still off trail', () async {
    await ph.walkTo(300, 0);
    await ph.stop();
    await ph.walkTo(300, 200);
    await ph.resume(back: false);
    await ph.walkTo(700, 200);
    await ph.takeMeBack();
    await ph.walkTo(450, 200);
    await ph.walkTo(450, 130); // off the trail
    expect(ph.warnings, contains(GuideSignal.offTrail));
    ph.alerts.heard.clear();
    await ph.walkTo(355, 130); // beside the unrecorded part now
    expect(ph.alerts.heard, isNot(contains(GuideSignal.backOnTrail)));
    expect(ph.alerts.heard, isNot(contains(GuideSignal.unrecorded)));
    expect(ph.app.follower.offTrail, isTrue);
  });

  test('going on by bike under trees: recording does start', () async {
    await ph.walkTo(200, 0);
    await ph.stop();
    ph.accuracyM = 20;
    ph.mps = 6;
    await ph.resume(back: false);
    expect(ph.rec.settling, isTrue);
    await ph.walkTo(700, 0);
    expect(ph.rec.settling, isFalse);
    expect(ph.rec.points.last.lat, closeTo(38 + 700 / 111195, 50 / 111195));
  });

  test('one failed write does not lose the rest', () async {
    await ph.walkTo(100, 0);
    (ph.rec.store as _Store).failTurn = true;
    await ph.takeMeBack();
    await ph.walkTo(50, 0);
    await ph.stop();
    final s = (await TrackStore(dir).loadLatest())!;
    expect(s.finished, isTrue);
    expect(trailDistance(s.points), closeTo(150, 12));
  });

  test('lost far from an unrecorded part still warns', () async {
    await ph.walkTo(300, 0);
    await ph.stop();
    await ph.walkTo(300, 100);
    await ph.resume(back: false);
    await ph.walkTo(500, 100);
    await ph.takeMeBack();
    await ph.walkTo(300, 100);
    await ph.walkTo(300, 50);
    await ph.walkTo(420, 45);
    expect(ph.warnings, contains(GuideSignal.offTrail));
  });

  test('came down unrecorded, then on to peak 2: not led over peak 1',
      () async {
    await ph.walkTo(600, 0);
    await ph.stop();
    await ph.walkTo(250, 0);
    await ph.resume(back: false);
    await ph.walkTo(250, 300);
    expect(ph.rec.home.alongM, closeTo(550, 15));
    expect(ph.rec.home.line.any((p) => p.gap), isFalse);
  });

  test('Take me back far from where it was stopped', () async {
    await ph.walkTo(400, 0);
    await ph.stop();
    await ph.walkTo(400, 60);
    await ph.resume(back: true);
    expect(ph.app.guidingHome, isTrue);
    await ph.walkTo(400, 0);
    await ph.walkTo(0, 0);
    await ph.settle();
    expect(ph.rec.state, RecState.stopped);
    expect(ph.rec.points.where((p) => p.gap).length, 1);
    expect(legDistance(ph.rec.points, ph.rec.legs, back: false),
        closeTo(400, 15));
  });

  test('deleted from the Library while walking on: can be saved again',
      () async {
    await ph.walkTo(200, 0);
    await ph.stop();
    final cat = (await repo.categories()).first.id;
    final id =
        await repo.save(name: 'x', categoryId: cat, points: ph.rec.points);
    ph.rec.markSaved(id, ph.rec.points.length);
    await ph.resume(back: false);
    await ph.walkTo(300, 0);
    await repo.delete(id);
    await ph.stop();
    await ph.settle();
    expect(ph.rec.savedId, isNull);
    expect(await repo.list(), isEmpty);
    expect((await TrackStore(dir).loadLatest())!.savedId, isNull);
  });

  test('the next day it is another journey', () async {
    await ph.walkTo(200, 0);
    await ph.stop();
    ph.later = const Duration(hours: 15);
    expect(ph.rec.canResume, isTrue);
    ph.later = const Duration(hours: 17);
    expect(ph.rec.canResume, isFalse);
    ph.rec.resume(back: false);
    expect(ph.rec.state, RecState.stopped);
  });

  test('Stop, Continue and Stop straight after each other', () async {
    await ph.walkTo(200, 0);
    final first = ph.rec.stop();
    await Future<void>.delayed(Duration.zero);
    ph.rec.resume(back: false);
    await first;
    expect(ph.rec.state, RecState.recording);
    await ph.walkTo(260, 0);
    await ph.stop();
    final s = (await TrackStore(dir).loadLatest())!;
    expect(s.finished, isTrue);
    expect(trailDistance(s.points), closeTo(260, 12));
  });

  test('a new recording starts with one part', () async {
    await ph.walkTo(100, 0);
    await ph.takeMeBack();
    await ph.walkTo(50, 0);
    await ph.app.follower.stop();
    await ph.rec.stop();
    await ph.rec.start(gpsReady: true);
    expect(ph.rec.legs, RouteLeg.single);
  });
}
