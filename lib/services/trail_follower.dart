import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/geo.dart';
import '../core/kalman.dart';
import '../core/point_filter.dart';
import '../core/trail_alarm.dart';
import '../core/trail_guide.dart';
import 'guide_alerts.dart';
import 'recorder.dart';

/// Guides you along a trail, back to its start or on to its end.
///
/// Lives outside any screen: it keeps going, and keeps warning, with the phone
/// locked in a pocket and after you leave the guiding screen, until [stop] or
/// until you arrive.
class TrailFollower extends ChangeNotifier {
  TrailFollower({
    required this.positions,
    this.releaseGps,
    this.alerts,
    this.logDir,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// GPS stream that keeps running in the background.
  final Stream<TrackPoint> Function() positions;

  /// Ends every other GPS use and completes when it has ended. The GPS plugin
  /// has ONE stream for the whole app: while the foreground-only warm-up holds
  /// it, a new listener silently gets that one, which stops with the screen.
  final Future<void> Function()? releaseGps;

  final GuideAlerts? alerts;

  /// Where the way back is logged (phone only), to check warnings afterwards.
  final Directory? logDir;
  final DateTime Function() _now;

  static const gpsLostAfter = Duration(seconds: 60);
  static const gpsLostRepeat = Duration(minutes: 5);

  /// Straight-line distance from where guiding began before "arrived" ends it.
  /// A saved loop starts where it ends.
  static const _travelledM = 30.0;

  final _fixes = StreamController<TrackPoint>.broadcast();

  /// Every GPS reading while guiding (for the GPS indicator).
  Stream<TrackPoint> get fixes => _fixes.stream;

  List<TrackPoint> _trail = const [];
  TrailGuide? _guide;
  TrailAlarm _alarm = TrailAlarm();
  PointFilter _filter = PointFilter();
  PositionSmoother _smoother = PositionSmoother();
  StreamSubscription<TrackPoint>? _sub;
  Timer? _watch;
  int _session = 0;

  String _title = '';
  int _color = 0xFFFF6B00;
  bool _towardStart = true;
  bool _active = false;
  bool _arrived = false;
  bool _gpsLost = false;
  bool _gpsBroken = false;
  TrackPoint? _me;
  TrailPosition? _pos;

  /// Where on the trail guiding began, when that is known.
  TrailPosition? _startPos;
  TrackPoint? _from;
  double _farthest = 0;
  DateTime? _lastGood;
  DateTime? _gpsLostTold;

  /// The same warning in a row, without having come back in between.
  GuideSignal? _ignored;

  List<TrackPoint> get trail => _trail;
  TrailGuide? get guide => _guide;
  String get title => _title;
  int get color => _color;
  bool get towardStart => _towardStart;

  /// Guiding right now (GPS on, warnings on).
  bool get active => _active;
  bool get arrived => _arrived;
  bool get gpsLost => _gpsLost;
  TrackPoint? get me => _me;
  TrailPosition? get pos => _pos;
  bool get offTrail => _alarm.offTrail && _pos != null && !_arrived;
  bool get wrongWay => _alarm.wrongWay && !_arrived;
  double? get remainingM {
    final p = _pos;
    return p == null ? null : _guide?.remainingM(p, towardStart: _towardStart);
  }

  bool isOn(List<TrackPoint> trail) =>
      _guide != null &&
      trail.length == _trail.length &&
      trail.first.time == _trail.first.time &&
      trail.last.time == _trail.last.time;

  Future<void> start({
    required List<TrackPoint> trail,
    required String title,
    int color = 0xFFFF6B00,
    bool towardStart = true,

    /// How far along the trail you are now. Settles which part you are on
    /// where the trail passes the same place twice.
    double? alongM,

    /// Resumed on the way: already walked enough to count as arriving.
    bool underWay = false,
  }) async {
    if (_active && isOn(trail)) return setTowardStart(towardStart);
    final session = ++_session;
    await _end();
    if (session != _session) return;
    _trail = List.unmodifiable(trail);
    _guide = TrailGuide(_trail);
    _title = title;
    _color = color;
    _towardStart = towardStart;
    _alarm = TrailAlarm();
    _filter = PointFilter();
    _smoother = PositionSmoother();
    _me = null;
    _pos = null;
    _startPos = alongM == null ? null : _guide!.at(alongM);
    _from = null;
    _farthest = underWay ? _travelledM : 0;
    _arrived = false;
    _gpsLost = false;
    _gpsBroken = false;
    _ignored = null;
    _lastGood = _now();
    _active = true;
    _openLog();
    await releaseGps?.call();
    if (session != _session) return;
    _listen();
    _watch = Timer.periodic(const Duration(seconds: 5), (_) => _checkGps());
    _tell(GuideSignal.started);
    notifyListeners();
  }

  void _listen() {
    _gpsBroken = false;
    _sub = positions().listen(_onFix, onError: (Object e) {
      // The plugin stops for good when Location is switched off. Say so now;
      // [restartGps] starts it again.
      debugPrint('[guide] GPS error: $e');
      _gpsBroken = true;
      _loseGps();
    });
  }

  /// The GPS stream died and needs a restart (see [restartGps]).
  bool get gpsBroken => _active && _gpsBroken;

  /// Let go of the GPS so the app's one stream can be opened again.
  Future<void> pauseGps() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  void resumeGps() {
    if (_active && _sub == null) _listen();
  }

  void setTowardStart(bool v) {
    if (v == _towardStart) return;
    _towardStart = v;
    _arrived = false;
    _alarm.turnAround();
    notifyListeners();
  }

  /// End guiding.
  Future<void> stop() async {
    _session++;
    await _end();
    await _safely(() => alerts?.clear());
  }

  Future<void> _end() async {
    _watch?.cancel();
    _watch = null;
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    if (!_active) return;
    _active = false;
    _write({'end': true});
    notifyListeners();
  }

  void _onFix(TrackPoint raw) {
    if (!_active) return;
    _fixes.add(raw);
    final guide = _guide!;
    if (!_filter.accept(raw)) {
      _write({...raw.toJson(), 'used': false});
      return;
    }
    _lastGood = _now();
    if (_gpsLost) {
      _gpsLost = false;
      _tell(GuideSignal.gpsBack);
    }
    final me = _smoother.update(raw);
    final pos = guide.locate(me, near: _pos ?? _startPos);
    _me = me;
    _pos = pos;
    _from ??= me;
    _farthest = math.max(_farthest, distanceBetween(_from!, me));
    final remaining = guide.remainingM(pos, towardStart: _towardStart);
    _write({...raw.toJson(), 'off': _round(pos.offTrailM), 'left': _round(remaining)});

    final goal = _towardStart ? _trail.first : _trail.last;
    if (distanceBetween(me, goal) < 15 &&
        remaining < 25 &&
        _farthest >= _travelledM) {
      _arrived = true;
      _tell(GuideSignal.arrived);
      _session++;
      unawaited(_end());
      return;
    }

    final warning = _alarm.update(
      offTrailM: pos.offTrailM,
      accuracyM: me.accuracyM,
      remainingM: remaining,
      shortestM:
          guide.shortestRemainingM(me, pos, towardStart: _towardStart),
      time: me.time,
    );
    switch (warning) {
      case TrailWarning.drifting:
        _tell(GuideSignal.drifting);
      case TrailWarning.offTrail:
        _tell(GuideSignal.offTrail);
      case TrailWarning.wrongWay:
        _tell(GuideSignal.wrongWay);
      case TrailWarning.backOnTrail:
        _tell(GuideSignal.backOnTrail);
      case null:
        if (_ignored == GuideSignal.wrongWay && !_alarm.wrongWay) {
          _ignored = null; // turned round
        }
    }
    notifyListeners();
  }

  void _checkGps() {
    if (!_active) return;
    if (_gpsLost) {
      // One missed buzz must not mean silence for the rest of the walk.
      if (_now().difference(_gpsLostTold!) >= gpsLostRepeat) {
        _gpsLostTold = _now();
        _tell(GuideSignal.gpsLost);
      }
      return;
    }
    if (_now().difference(_lastGood!) >= gpsLostAfter) _loseGps();
  }

  void _loseGps() {
    if (!_active || _gpsLost) return;
    _gpsLost = true;
    _gpsLostTold = _now();
    _tell(GuideSignal.gpsLost);
    notifyListeners();
  }

  void _tell(GuideSignal s) {
    final loud = s == _ignored;
    _ignored = switch (s) {
      GuideSignal.offTrail || GuideSignal.wrongWay || GuideSignal.gpsLost => s,
      _ => null,
    };
    _write({'told': s.name, if (loud) 'loud': true, 't': _now().toUtc().millisecondsSinceEpoch});
    final pos = _pos, me = _me;
    double? away;
    String? toward;
    if (pos != null && me != null) {
      away = pos.offTrailM;
      toward = compassPoint(bearingDeg(me, _guide!.pointAtAlong(pos.alongM)));
    }
    unawaited(_safely(() => alerts?.tell(
          s,
          awayM: away,
          toward: toward,
          towardStart: _towardStart,
          gpsOff: _gpsBroken,
          loud: loud,
        )));
  }

  /// A failing alert must never stop the guiding itself.
  Future<void> _safely(Future<void>? Function() f) async {
    try {
      await f();
    } catch (e) {
      debugPrint('[guide] alert failed: $e');
      _write({'alertError': '$e'});
    }
  }

  static double _round(double v) => (v * 10).round() / 10;

  // --- log -----------------------------------------------------------------

  File? _log;
  Future<void> _writes = Future.value();

  /// Completes when the log is on disk.
  Future<void> idle() => _writes;

  void _openLog() {
    final dir = logDir;
    if (dir == null) return;
    final t = _now().toUtc().toIso8601String();
    final stamp = t.substring(0, 19).replaceAll(RegExp('[-:]'), '');
    _log = File('${dir.path}/follow_${stamp.replaceAll('T', '_')}.jsonl');
    _write({
      'towardStart': _towardStart,
      'trail': [
        for (final p in _trail) [p.lat, p.lon]
      ],
    });
  }

  void _write(Map<String, Object?> line) {
    final f = _log;
    if (f == null) return;
    _writes = _writes.then((_) async {
      try {
        await f.writeAsString('${jsonEncode(line)}\n', mode: FileMode.append);
      } catch (e) {
        debugPrint('[guide] log: $e');
      }
    });
  }

  @override
  void dispose() {
    _session++;
    _watch?.cancel();
    _sub?.cancel();
    _fixes.close();
    super.dispose();
  }
}

/// Restarts GPS after it died (Location switched off and on again). Call when
/// the app is on screen: Android lets an app start background location only
/// then. Recording and guiding share the plugin's one stream, so both must let
/// go before either listens again; otherwise they rejoin the dead one.
Future<void> restartGps(TrailFollower follower, Recorder recorder) async {
  if (!follower.gpsBroken && !recorder.gpsBroken) return;
  await follower.pauseGps();
  await recorder.pauseGps();
  follower.resumeGps();
  recorder.resumeGps();
}
