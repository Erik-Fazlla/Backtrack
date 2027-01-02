import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/geo.dart';
import '../core/gps_gate.dart';
import '../core/jump_check.dart';
import '../core/kalman.dart';
import '../core/point_filter.dart';
import '../core/route.dart';
import 'track_store.dart';

enum RecState { idle, waitingForFix, recording, stopped }

/// Recording state machine:
/// idle -> waitingForFix -> recording -> stopped.
class Recorder extends ChangeNotifier {
  Recorder({
    required this.store,
    required this.positions,
    DateTime Function()? now,
    PointFilter? filter,
    this.minSpacingM = 5,
    PositionSmoother? smoother,
    GpsWarmup? warmup,
    JumpCheck? jumps,
    this.sessionMeta,
    this.onStreet,
  })  : _now = now ?? DateTime.now,
        _filter = filter ?? PointFilter(),
        _smoother = smoother ?? PositionSmoother(),
        _jumps = jumps ?? JumpCheck(),
        // Stricter than before: ~8 s of fixes <= 8 m that agree within
        // 6 m. Phones report small accuracy while still sliding into place.
        _warmup = warmup ??
            GpsWarmup(requiredFixes: 8, maxAccuracyM: 8, maxSpreadM: 6);

  final GpsWarmup _warmup;
  final JumpCheck _jumps;

  /// Fallback rule (5 fixes <= 15 m within 10 m) used after [_maxStrictWait].
  final GpsWarmup _looseWarmup = GpsWarmup();
  static const _maxStrictWait = Duration(seconds: 30);
  DateTime? _firstWarmupFix;

  /// Written as the first line of each raw log (e.g. GPS mode used).
  final Map<String, Object?> Function()? sessionMeta;

  /// Does the phone hold the direction to the street now? Marks the trail.
  final bool Function()? onStreet;

  /// How many settled fixes we have while waiting for GPS (UI hint).
  int get warmupProgress => _warmup.progress;
  int get warmupRequired => _warmup.requiredFixes;

  bool _moving = false;
  /// False while GPS says you are standing still (trail is paused).
  bool get moving => _moving;

  /// Save a smoothed point only after moving this far from the last one.
  final double minSpacingM;
  final PositionSmoother _smoother;

  final TrackStore store;
  final Stream<TrackPoint> Function() positions;
  final DateTime Function() _now;
  final PointFilter _filter;

  RecState _state = RecState.idle;
  RecState get state => _state;

  final List<TrackPoint> _points = [];
  List<TrackPoint> get points => List.unmodifiable(_points);

  List<RouteLeg> _legs = RouteLeg.single;

  /// The parts walked so far: going, returning, going somewhere else...
  List<RouteLeg> get legs => _legs;
  bool get goingBack => _legs.last.back;
  bool get active => _wantsGps;

  /// The way back to the start from here.
  WayHome get home => wayHome(_points, _legs);

  /// Its line stays the same while you walk it back.
  List<TrackPoint>? _homeLine;

  /// Far enough into this way back that reaching the start means arriving.
  bool get underWayBack =>
      goingBack &&
      _points.skip(_legs.last.start).any(
          (p) => distanceBetween(p, _points[_legs.last.start]) >= 30);

  /// Is [trail] the way home of the recording that is running?
  bool isHome(List<TrackPoint> trail) {
    if (!active || !goingBack) return false;
    final h = _homeLine ??= home.line;
    return h.length == trail.length &&
        h.isNotEmpty &&
        h.first.time == trail.first.time &&
        h.last.time == trail.last.time;
  }

  /// Back where it began, on the way back.
  bool get isBackAtStart =>
      goingBack &&
      _points.length - _legs.last.start > 1 &&
      distanceBetween(_points.last, _points.first) < 40;

  /// Turn round, or off to a new destination ([back] false). Recording goes on.
  void turnTo({required bool back}) {
    if (!active || _points.length < 2 || back == goingBack) return;
    // What is held back was walked before the turn.
    _jumps.flush().forEach(_use);
    _legs = turn(_legs, back: back, count: _points.length);
    _homeLine = null;
    _write(() => store.appendTurn(back: back));
    notifyListeners();
  }

  TrackPoint? _latest;
  /// Latest raw fix (even rejected ones) for the "you are here" dot.
  TrackPoint? get latest => _latest;
  double? get lastAccuracyM => _latest?.accuracyM;

  double _distanceM = 0;
  double get distanceM => _distanceM;

  DateTime? _startedAt;
  DateTime? get startedAt => _startedAt;

  StreamSubscription<TrackPoint>? _sub;
  Object? _error;
  Object? get error => _error;

  /// The journey in the Library made from this recording (null = not saved).
  int? get savedId => _savedId;
  int? _savedId;
  int _savedCount = 0;

  /// Walked on since it was saved.
  bool get changedSinceSaved =>
      _savedId != null && _points.length != _savedCount;

  void markSaved(int? id, int count) {
    _savedId = id;
    _savedCount = count;
    _write(() => store.appendSaved(id, count));
    notifyListeners();
  }

  /// Later than this it is another trip, not the same journey.
  static const _sameJourney = Duration(hours: 16);

  /// Stopped, but the journey is not over: it can go on where you are.
  bool get canResume =>
      _state == RecState.stopped &&
      _points.length >= 2 &&
      !isBackAtStart &&
      _now().difference(_points.last.time) < _sameJourney;

  /// Go on with the same journey after Stop: home ([back]) or further.
  void resume({required bool back, bool gpsReady = false}) {
    if (!canResume) return;
    _write(() => store.reopen());
    _resetGps();
    if (gpsReady) _warmup.markReady();
    _resumed = true;
    _state = RecState.recording;
    _listen();
    turnTo(back: back);
    notifyListeners();
  }

  /// Nothing saved since recording went on: the next point may be far from
  /// the last one.
  bool _resumed = false;

  /// Going on, but the GPS has not settled: nothing is recorded yet.
  bool get settling => _state == RecState.recording && !_warmup.ready;

  /// Under trees or on a bike the fixes may never agree. Losing the way is
  /// worse than a rough first point; [_filter] still drops bad ones.
  static const _maxResumeWait = Duration(seconds: 15);

  TrackPoint _markGap(TrackPoint p) =>
      _resumed && _points.isNotEmpty && distanceBetween(_points.last, p) > gapM
          ? p.afterGap()
          : p;

  void _resetGps() {
    _homeLine = null;
    _latest = null;
    _lastGood = null;
    _moving = false;
    _recent.clear();
    _jumps.reset();
    _filter.reset();
    _smoother.reset();
    _warmup.reset();
    _looseWarmup.reset();
    _firstWarmupFix = null;
    _firstStart = null;
  }

  /// [gpsReady]: the warm-up indicator was already green, so the GPS has
  /// settled; record from the first fix. [prelude]: fixes seen while
  /// warming up, written to the raw GPS log for diagnosis.
  Future<void> start(
      {bool gpsReady = false, List<TrackPoint> prelude = const []}) async {
    _points.clear();
    _legs = RouteLeg.single;
    _resetGps();
    _distanceM = 0;
    _resumed = false;
    _savedId = null;
    _savedCount = 0;
    if (gpsReady) _warmup.markReady();
    _startedAt = _now();
    await _writes; // late ones belong to the last session
    await store.startSession(_startedAt!,
        meta: sessionMeta?.call(), prelude: prelude);
    _state = RecState.waitingForFix;
    _listen();
    notifyListeners();
  }

  /// Reload the latest session after an app restart.
  /// Returns true if an unfinished session was resumed.
  Future<bool> restore() async {
    final s = await store.loadLatest();
    if (s == null || s.points.isEmpty) return false;
    _points
      ..clear()
      ..addAll(s.points);
    _legs = s.legs;
    _savedId = s.savedId;
    _savedCount = s.savedCount;
    store.last = s.file;
    _homeLine = null;
    _distanceM = trailDistance(_points);
    _startedAt = _points.first.time;
    _jumps.reset();
    _filter.reset();
    _smoother.reset();
    for (final p in _points) {
      _filter.accept(p);
      _smoother.update(p);
    }
    if (s.finished) {
      _state = RecState.stopped;
      notifyListeners();
      return false;
    }
    store.resume(s.file);
    // You may have walked on while the app was closed.
    _resumed = true;
    // Already had a settled fix before the restart: no warm-up needed.
    _warmup.markReady();
    _state = RecState.recording;
    _listen();
    notifyListeners();
    return true;
  }

  void _listen() {
    _sub?.cancel();
    _error = null;
    _sub = positions().listen(_onFix, onError: (Object e) {
      _error = e;
      notifyListeners();
    });
  }

  bool get _wantsGps =>
      _state == RecState.waitingForFix || _state == RecState.recording;

  /// The GPS stream died while recording (Location was switched off).
  bool get gpsBroken => _wantsGps && _error != null;

  /// Let go of the GPS so the app's one stream can be opened again.
  Future<void> pauseGps() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  void resumeGps() {
    if (_wantsGps && _sub == null) _listen();
  }

  /// Disk writes are chained so points land in order even when fixes
  /// arrive faster than the file system flushes.
  Future<void> _writes = Future.value();

  /// One failed write must not keep the ones after it off the disk.
  Future<void> _write(Future<void> Function() f) =>
      _writes = _writes.then((_) async {
        try {
          await f();
        } catch (e) {
          debugPrint('[rec] write failed: $e');
        }
      });

  /// Completes when every accepted point is on disk.
  Future<void> idle() => _writes;

  void _onFix(TrackPoint p) {
    if (_state != RecState.waitingForFix && _state != RecState.recording) {
      return;
    }
    _latest = _markGap(p);
    _write(() => store.appendRaw(p)); // diagnosis log

    // 0. wait until the GPS has settled (no lines drawn while it converges)
    if (!_warmup.ready) {
      _firstWarmupFix ??= p.time;
      final strict = _warmup.feed(p);
      final loose = _looseWarmup.feed(p);
      // Never block forever: under trees accuracy can stay at +-10-15 m.
      // After 30 s of fixes, the looser old rule is good enough.
      final waited = p.time.difference(_firstWarmupFix!);
      if (strict ||
          (loose && (_resumed || waited >= _maxStrictWait)) ||
          (_resumed && waited >= _maxResumeWait)) {
        _warmup.markReady();
        _filter.reset();
        _smoother.reset();
      } else {
        notifyListeners();
        return;
      }
    }
    // 1. the GPS jumped where you cannot have walked: wait and see. Until
    // then you are shown where your speed says you are.
    _jumps.add(p).forEach(_use);
    if (_jumps.expected case final e?) _latest = _markGap(e);
    notifyListeners();
  }

  void _use(TrackPoint p) {
    // 2. drop bad fixes (poor accuracy, impossible speed) on the raw data
    if (_filter.accept(p)) {
      _recent.add(p);
      while (_recent.isNotEmpty &&
          p.time.difference(_recent.first.time) > _moveWindow) {
        _recent.removeAt(0);
      }
      // Doppler speed says still, but some phones (seen with Google/fused
      // location) report ~0 m/s while you walk. Real displacement over the
      // last 10 s overrides it; standing-still drift rarely gets that far.
      _moving = isMoving(p) || _displacedSteadily();
      final last = _points.isEmpty ? null : _points.last;
      if (_moving) _firstStart = null;
      // 3. standing still: GPS drifts but Doppler speed is ~0 -> freeze
      if (last != null && !_moving) {
        // The first readings still slide into place: until you walk off, the
        // start follows them. This is the spot you want to come back to.
        _refineStart(p);
        return;
      }
      // 4. smooth jitter
      final at = _markGap(_smoother.update(p));
      final s = onStreet?.call() ?? false ? at.onStreet() : at;
      _latest = s;
      _lastGood = s;
      // 5. save only after real movement
      if (last == null || distanceBetween(last, s) >= minSpacingM) {
        if (last != null && !s.gap) _distanceM += distanceBetween(last, s);
        _points.add(s);
        _resumed = false;
        if (last == null) {
          _firstStart = s;
          _startSeen = p.time;
        }
        _state = RecState.recording;
        _write(() => store.append(s));
      }
    }
  }

  static const _startStepM = 0.5;
  static const _startMaxM = 10.0;
  static const _startFor = Duration(seconds: 90);
  static const _startGap = Duration(seconds: 5);

  /// The start as first recorded, while it may still be corrected. Null once
  /// you walked, and after a restart: then you may be somewhere else.
  TrackPoint? _firstStart;
  DateTime? _startSeen;

  void _refineStart(TrackPoint raw) {
    final first = _firstStart, seen = _startSeen;
    if (first == null || seen == null || _points.length != 1) return;
    _startSeen = raw.time;
    if (raw.time.difference(seen) > _startGap ||
        raw.time.difference(first.time) > _startFor) {
      _firstStart = null;
      return;
    }
    var s = _smoother.update(raw);
    _latest = s;
    _lastGood = s;
    if (distanceBetween(first, s) > _startMaxM) {
      // Too far for settling: you are walking and the phone says you are not.
      _firstStart = null;
      s = first;
    } else if (distanceBetween(_points[0], s) < _startStepM) {
      return;
    }
    _points[0] = s;
    _write(() => store.appendStart(s));
  }

  /// Latest smoothed position that passed the filters, saved or not.
  TrackPoint? _lastGood;

  /// Recent accepted raw fixes, for the displacement-based moving check.
  final List<TrackPoint> _recent = [];
  static const _moveWindow = Duration(seconds: 10);
  static const double _moveWindowMinM = 10;

  /// Further in one go than a walk or a bicycle ride explains, also when the
  /// phone reports no speed.
  static bool _leapt(TrackPoint a, TrackPoint b) {
    final s = b.time.difference(a.time).inMilliseconds / 1000;
    final v = math.max(a.speedMps ?? 0, b.speedMps ?? 0);
    return distanceBetween(a, b) > (v + _leapM) * math.max(1, s);
  }

  static const _leapM = 8.0;

  /// Moved at least 10 m in the last 10 s, in a fairly straight line (net
  /// distance >= 80 % of the path). Standing-still drift zig-zags, so its
  /// net displacement is a small share of its path. Jumps do not count.
  bool _displacedSteadily() {
    if (_recent.length < 3) return false;
    final cos = math.cos(_recent.first.lat * math.pi / 180);
    var north = 0.0, east = 0.0, path = 0.0;
    for (var i = 1; i < _recent.length; i++) {
      final a = _recent[i - 1], b = _recent[i];
      if (_leapt(a, b)) continue;
      north += (b.lat - a.lat) * 111195;
      east += (b.lon - a.lon) * 111195 * cos;
      path += distanceBetween(a, b);
    }
    final net = math.sqrt(north * north + east * east);
    if (net < _moveWindowMinM) return false;
    return net >= 0.8 * path;
  }

  Future<void> stop() async {
    if (!active || _stopping) return;
    _stopping = true;
    try {
      await _stop();
    } finally {
      _stopping = false;
    }
  }

  bool _stopping = false;

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    _jumps.flush().forEach(_use);
    // The last few metres are usually under the spacing threshold and would
    // be lost, leaving the loop open. Save where we really ended.
    final end = _lastGood;
    if (end != null && _points.isNotEmpty) {
      final d = distanceBetween(_points.last, end);
      if (d >= 1) {
        _distanceM += d;
        _points.add(end);
        _write(() => store.append(end));
      }
    }
    _lastGood = null;
    _state = RecState.stopped;
    // In line with the points, so going on again can follow at any time.
    final done = _write(store.finish);
    _stopping = false;
    notifyListeners(); // UI flips at once; disk work follows
    await done;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
