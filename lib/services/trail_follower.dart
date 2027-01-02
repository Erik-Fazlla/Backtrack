import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/facing.dart';
import '../core/geo.dart';
import '../core/kalman.dart';
import '../core/leaving.dart';
import '../core/point_filter.dart';
import '../core/steps_back.dart';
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
    this.inFront,
    this.phoneDirection,
    this.onWalking,
    this.chip,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    alerts?.onNoticed = noticed;
  }

  /// GPS stream that keeps running in the background.
  final Stream<TrackPoint> Function() positions;

  /// Ends every other GPS use and completes when it has ended. The GPS plugin
  /// has ONE stream for the whole app: while the foreground-only warm-up holds
  /// it, a new listener silently gets that one, which stops with the screen.
  final Future<void> Function()? releaseGps;

  final GuideAlerts? alerts;

  /// Is the app open on the screen? Then one alarm is enough: you see it.
  final bool Function()? inFront;

  /// The direction you walk in, once per position while you do.
  final void Function(double deg)? onWalking;

  /// Where the GPS chip itself says you are; null when it is not sure.
  final TrackPoint? Function()? chip;

  /// What the compass says, for the log.
  final Map<Object?, Object?>? Function()? phoneDirection;

  /// Where the way back is logged (phone only), to check warnings afterwards.
  final Directory? logDir;
  final DateTime Function() _now;

  static const gpsLostAfter = Duration(seconds: 60);
  static const gpsLostRepeat = Duration(minutes: 5);

  /// Noticed, but still off the trail after this long: the alarm rings again.
  static const noticedFor = Duration(seconds: 60);

  /// Straight-line distance from where guiding began before "arrived" ends it.
  /// A saved loop starts where it ends.
  static const _travelledM = 30.0;

  final _fixes = StreamController<TrackPoint>.broadcast();

  /// Every GPS reading while guiding (for the GPS indicator).
  Stream<TrackPoint> get fixes => _fixes.stream;

  List<TrackPoint> _trail = const [];
  TrailGuide? _guide;
  TrailAlarm _alarm = TrailAlarm();
  Leaving _leaving = Leaving();
  PointFilter _filter = PointFilter();
  PositionSmoother _smoother = PositionSmoother();
  WalkingDirection _walking = WalkingDirection();
  bool _hadWalking = false;
  final _steps = StepsBack();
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
  /// The unrecorded part you are crossing.
  ({double fromM, double toM})? _gap;
  final _gapsTold = <double>{};
  bool get unrecorded => _gap != null && _active;

  /// How far off the straight guess is still fine: a real path bends. Never
  /// so far that you could be lost without a word.
  static const _maxSlackM = 75.0;
  double get _gapSlackM => switch (_gap) {
        final g? => math.min(_maxSlackM, (g.toM - g.fromM) / 2),
        null => 0,
      };

  void _crossGap(TrailGuide guide, TrailPosition pos) {
    // Off the recorded trail already: coming past a guess is not being back.
    if (_alarm.offTrail && _gap == null) return;
    // Nearer to the recorded trail its own, stricter limits count again.
    final gap = _gap = guide.gapAt(pos.alongM);
    if (gap != null && _gapsTold.add(gap.fromM)) _tell(GuideSignal.unrecorded);
  }

  /// Across an unrecorded part: straight to where the trail goes on.
  TrackPoint? _gapAim(TrackPoint me, TrailPosition pos, TrailGuide guide) {
    final g = _gap;
    if (g == null || pos.alongM < g.fromM || pos.alongM > g.toM) return null;
    final far = guide.pointAtAlong(_towardStart ? g.fromM : g.toM);
    return distanceBetween(me, far) < 20 ? null : far;
  }

  /// Where the arrow points, or null (no position yet).
  TrackPoint? get aim {
    final me = _me, pos = _pos, guide = _guide;
    if (me == null || pos == null || guide == null) return null;
    return goingBackSteps
        ? _steps.aim(me)
        : _gapAim(me, pos, guide) ??
            guide.aimPoint(pos, towardStart: _towardStart);
  }

  /// Off the trail and led back the way you came.
  ///
  /// Only while the alarm says off trail: with a GPS offset, or on a path
  /// beside the trail, your own steps lead backwards while you walk the right
  /// way.
  bool get goingBackSteps => _alarm.offTrail && _steps.steps.length > 1;
  List<TrackPoint> get stepsBack =>
      goingBackSteps ? [..._steps.steps, _me!] : const [];

  /// The direction you walk in, from the GPS; null when not walking.
  double? get walkingDeg {
    final me = _me, last = _lastGood;
    if (me == null || last == null) return null;
    // No new positions: you may have turned round since.
    if (_now().difference(last) > WalkingDirection.keep) return null;
    return _walking.at(me.time);
  }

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
    _leaving = Leaving();
    _filter = PointFilter();
    _smoother = PositionSmoother();
    _walking = WalkingDirection();
    _steps.clear();
    _gap = null;
    _gapsTold.clear();
    _me = null;
    _pos = null;
    _startPos = alongM == null ? null : _guide!.at(alongM);
    _from = null;
    _farthest = underWay ? _travelledM : 0;
    _arrived = false;
    _gpsLost = false;
    _gpsBroken = false;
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
    _quiet();
    _noticed = null;
    _wrongFarM = null;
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
    _quiet();
    _noticed = null;
    _wrongFarM = null;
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

  /// The blended position must have left the line this far itself. On the
  /// line, a chip that strays in a narrow street must not raise an alarm.
  static const _leavingM = 8.0;

  /// The most the blended position was seen to be behind, and a bit.
  static const _maxBehindM = 25.0;

  /// How far off the trail you are for the warnings. The blended position
  /// runs behind when you walk away (16 to 22 m on 2026-12-31), so once it is
  /// leaving the line the chip counts if that is further off.
  double _sooner(double offM, double? chipM) =>
      chipM == null || offM < _leavingM
          ? offM
          : math.max(offM, math.min(chipM, offM + _maxBehindM));

  double _warnOffM = 0;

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
    _walking.add(raw);
    _crossGap(guide, pos);
    pos.offTrailM <= TrailAlarm.clearM
        ? _steps.onTrail(guide.pointAtAlong(pos.alongM), me)
        : _steps.offTrail(me, pos.offTrailM);
    _from ??= me;
    _farthest = math.max(_farthest, distanceBetween(_from!, me));
    final remaining = guide.remainingM(pos, towardStart: _towardStart);
    if ((me.speedMps ?? 0) >= WalkingDirection.minSpeedMps) {
      if (walkingDeg case final w?) onWalking?.call(w);
    }
    final chipAt = chip?.call();
    final chipOff = chipAt == null
        ? null
        : math.min(guide.locate(chipAt, near: pos).offTrailM,
            guide.locate(chipAt).offTrailM);
    _warnOffM = _sooner(pos.offTrailM, chipOff);
    final leaving = _leaving.add(me, pos.offTrailM, warnM: _warnOffM);
    final street = guide.streetAt(pos.alongM) && !leaving;
    void log() => _write({
          ...raw.toJson(),
          'off': _round(pos.offTrailM),
          if (chipOff != null) 'chipOff': _round(chipOff),
          'left': _round(remaining),
          if (_gap != null) 'gap': true,
          if (street) 'street': true,
          if (leaving) 'leaving': true,
          ..._logDirection(me),
        });

    final goal = _towardStart ? _trail.first : _trail.last;
    if (distanceBetween(me, goal) < 15 &&
        remaining < 25 &&
        _farthest >= _travelledM) {
      _arrived = true;
      log();
      _tell(GuideSignal.arrived);
      _session++;
      unawaited(_end());
      return;
    }

    final wasOff = _alarm.offTrail;
    final slack = _gapSlackM;
    // Where you are along a guessed line says nothing about your direction;
    // getting further from its end does. Half, because paths wind.
    final guessed = switch (_gap) {
      final g? when pos.alongM > g.fromM && pos.alongM < g.toM =>
        (_towardStart ? g.fromM : guide.lengthM - g.toM) +
            distanceBetween(me,
                    guide.pointAtAlong(_towardStart ? g.fromM : g.toM)) /
                2,
      _ => null,
    };
    final warning = _alarm.update(
      offTrailM: math.max(0, _warnOffM - slack),
      nearestM:
          math.max(0, _sooner(guide.locate(me).offTrailM, chipOff) - slack),
      accuracyM: me.accuracyM,
      remainingM: guessed ?? remaining,
      shortestM: guessed ??
          guide.shortestRemainingM(me, pos, towardStart: _towardStart),
      time: me.time,
      street: street,
    );
    // Back, though perhaps beside the line: steps count from here.
    if (wasOff && !_alarm.offTrail) _steps.onTrail(me, me);
    log();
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
        _quietWhenTurned(pos.offTrailM);
        _followWrongWay(remaining);
    }
    notifyListeners();
  }

  void _checkGps() {
    if (!_active) return;
    // The arrow must not go on using an old walking direction.
    final has = walkingDeg != null;
    if (_hadWalking && !has) notifyListeners();
    _hadWalking = has;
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

  /// The alarm that is ringing until you notice it.
  GuideSignal? _ringing;

  /// A warning can be heard now. For the spoken directions, which wait.
  bool get sounding =>
      _ringing != null || (_soundUntil?.isAfter(_now()) ?? false);
  DateTime? _soundUntil;

  /// The furthest from the trail while it rings.
  double _ringFarM = 0;

  /// Positions in a row that say you are coming back: one GPS jump must not
  /// end the alarm.
  int _turnedFixes = 0;
  static const _turnedHold = 3;

  /// The alarm you last noticed, and when.
  (GuideSignal, DateTime)? _noticed;

  /// Warnings that must not be missed: they ring until noticed.
  static bool _mustNotice(GuideSignal s) => switch (s) {
        GuideSignal.offTrail ||
        GuideSignal.wrongWay ||
        GuideSignal.gpsLost =>
          true,
        _ => false,
      };

  /// You reacted: Silence, phone unlocked or app opened.
  void noticed(String how) {
    final s = _ringing;
    if (s == null) return;
    _noticed = (s, _now());
    if (s == GuideSignal.wrongWay) {
      _wrongTold = _now();
      _wrongAgainM = (_wrongFarM ?? 0) + _wrongOnM;
    }
    _write({'noticed': s.name, 'how': how, 't': _now().toUtc().millisecondsSinceEpoch});
    _quiet();
  }

  void _quiet() {
    if (_ringing == null) return;
    _ringing = null;
    unawaited(_safely(() => alerts?.quiet()));
  }

  /// Walking back is noticing too.
  void _quietWhenTurned(double offM) {
    if (_ringing != GuideSignal.offTrail) return;
    _ringFarM = math.max(_ringFarM, offM);
    final turned = offM <= _ringFarM - TrailAlarm.approachM;
    _turnedFixes = turned ? _turnedFixes + 1 : 0;
    if (_turnedFixes < _turnedHold) return;
    _write({'noticed': _ringing!.name, 'how': 'turned', 't': _now().toUtc().millisecondsSinceEpoch});
    _quiet();
  }

  /// Told "wrong way" and not turned round yet: the most distance left since.
  double? _wrongFarM;
  int _wrongTurnedFixes = 0;
  DateTime? _wrongTold;

  /// After noticing it, only walking on the wrong way rings again.
  double _wrongAgainM = 0;
  static const _turnedM = 20.0;
  static const _wrongOnM = 10.0;

  /// The rules say "wrong way" once per 100 m. Until you really turn round it
  /// must keep ringing, and come back if something else interrupted it.
  void _followWrongWay(double remaining) {
    if (_wrongFarM == null) return;
    final far = _wrongFarM = math.max(_wrongFarM!, remaining);
    _wrongTurnedFixes =
        remaining <= far - _turnedM ? _wrongTurnedFixes + 1 : 0;
    if (_wrongTurnedFixes >= _turnedHold) {
      _wrongFarM = null;
      if (_ringing == GuideSignal.wrongWay) {
        _write({'noticed': 'wrongWay', 'how': 'turned', 't': _now().toUtc().millisecondsSinceEpoch});
        _quiet();
      }
      return;
    }
    if (_ringing == null &&
        remaining >= _wrongAgainM &&
        _now().difference(_wrongTold!) >= noticedFor) {
      _tell(GuideSignal.wrongWay);
    }
  }

  void _tell(GuideSignal s) {
    // Hovering beside the trail says nothing about the direction.
    if (_ringing == GuideSignal.wrongWay &&
        (s == GuideSignal.drifting ||
            s == GuideSignal.unrecorded ||
            s == GuideSignal.backOnTrail)) {
      return;
    }
    if (s == GuideSignal.offTrail) _wrongFarM = null;
    if (s == GuideSignal.wrongWay && _wrongFarM == null) {
      _wrongFarM = 0;
      _wrongTurnedFixes = 0;
      _wrongAgainM = 0;
      _wrongTold = _now();
    }
    final ring = _mustNotice(s) && !(inFront?.call() ?? false);
    if (_mustNotice(s)) {
      if (_noticed case (final was, final at)
          when was == s && _now().difference(at) < noticedFor) {
        return;
      }
    } else {
      _noticed = null;
    }
    if (ring) {
      if (_ringing != s) {
        _ringFarM = 0;
        _turnedFixes = 0;
      }
      _ringing = s;
    } else {
      _quiet();
    }
    if (s == GuideSignal.wrongWay) _wrongTold = _now();
    _soundUntil = _now().add(Duration(milliseconds: guideSound(s)));
    _write({
      'told': s.name,
      if (ring) 'ring': true,
      't': _now().toUtc().millisecondsSinceEpoch,
    });
    final pos = _pos, me = _me;
    double? away;
    String? toward;
    if (pos != null && me != null) {
      away = math.max(_warnOffM, pos.offTrailM);
      toward = compassPoint(bearingDeg(me, _guide!.pointAtAlong(pos.alongM)));
    }
    unawaited(_safely(() => alerts?.tell(
          s,
          awayM: away,
          toward: toward,
          towardStart: _towardStart,
          gpsOff: _gpsBroken,
          ring: ring,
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

  /// For the log only: whatever goes wrong here must not stop a warning.
  Map<String, Object?> _logDirection(TrackPoint me) {
    try {
      return _direction(me);
    } catch (e) {
      return {'dirError': '$e'};
    }
  }

  Map<String, Object?> _direction(TrackPoint me) {
    final to = aim;
    return {
      if (to != null) 'aim': _round(bearingDeg(me, to)),
      if (goingBackSteps) 'steps': _round(_steps.lengthM),
      'walk': ?walkingDeg?.roundToDouble(),
      if (phoneDirection?.call() case final d?)
        'dir': {
          for (final e in d.entries)
            '${e.key}': switch (e.value) {
              final double v when !v.isFinite => null,
              final double v => (v * 100).round() / 100,
              final v => v,
            },
        },
    };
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
      'streets': [
        for (final (i, p) in _trail.indexed)
          if (p.street) i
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
