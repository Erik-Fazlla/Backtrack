import 'dart:math' as math;

/// What the walker should be told right now.
enum TrailWarning {
  /// Leaving the line: a short sound and buzz.
  drifting,

  /// Clearly off the trail. Repeats until you come back.
  offTrail,

  /// On the trail, but walking away from the goal.
  wrongWay,

  /// Back on the line after a warning.
  backOnTrail,
}

/// Decides when to warn. Pure rules, no clock and no GPS of its own.
///
/// Distances come from replaying real walks (2026-12-30): the old rule, 30 m
/// for 10 s, spoke up only at about 45 m. GPS on a good fix strays up to about
/// 20 m from an earlier walk on the same street, so 20 m is the floor.
class TrailAlarm {
  static const driftM = 20.0;
  static const driftHold = Duration(seconds: 2);
  static const offM = 30.0;
  static const offHold = Duration(seconds: 2);
  static const clearM = 15.0;

  /// Added to [driftM] and [offM] beside a trail recorded while the phone held
  /// the direction to the street: on 2027-01-02 such a trail lay 31 m from the
  /// path really walked, and rang twice for nothing. Not when you walk straight
  /// away from it (see Leaving).
  static const streetM = 15.0;

  /// Hovering between [clearM] and [driftM] this long also counts as back:
  /// a parallel path or a GPS offset must not keep the warning up for ever.
  static const softClear = Duration(seconds: 15);
  static const nudgeGap = Duration(seconds: 60);
  static const repeatEvery = Duration(seconds: 15);

  /// Coming at least this much closer between repeats counts as "heading
  /// back": stay quiet.
  static const approachM = 8.0;
  static const wrongWayM = 40.0;
  static const wrongWayRepeatM = 100.0;

  /// Further than this when guiding starts means you are still on your way
  /// to the trail: no warnings until you reach it.
  static const joinM = 100.0;

  bool? _joined;
  int _level = 0;
  DateTime? _farSince;
  DateTime? _veryFarSince;
  DateTime? _nearSince;
  DateTime? _lastNudge;

  /// The current level began without a buzz.
  bool _silent = false;
  DateTime? _lastWarning;
  double _lastWarningM = 0;

  DateTime? _lastTime;
  double? _lastRemaining;

  /// The shortest distance left counts only when it lasts: another part of
  /// the trail slips in and out of reach with GPS noise.
  static const _shortestHold = Duration(seconds: 30);
  double _shortest = 0;
  DateTime? _shortestTime;
  double _minRemaining = double.infinity;
  double _minShortest = double.infinity;
  double? _wrongAt;

  /// Off the trail (or not on it yet).
  bool get offTrail => _level > 0 || _joined == false;
  bool get wrongWay => _wrongAt != null && !offTrail;

  /// Feed every good position. [remainingM] is the distance left from where
  /// you are on the trail, [shortestM] the same over every part of the trail
  /// passing here (see TrailGuide.shortestRemainingM). [nearestM] is the
  /// distance to the nearest part of the trail, whichever part you are on.
  TrailWarning? update({
    required double offTrailM,
    required double nearestM,
    required double accuracyM,
    required double remainingM,
    required double shortestM,
    required DateTime time,
    bool street = false,
  }) {
    // A poor fix (trees, tall buildings) needs more distance to be sure.
    final slack = math.max(0.0, accuracyM - 10) + (street ? streetM : 0);
    _joined ??= offTrailM <= joinM;
    if (!_joined!) {
      if (offTrailM > driftM) return null;
      _joined = true;
    }
    return _distance(offTrailM, nearestM, slack, time) ??
        _direction(remainingM, shortestM, time);
  }

  TrailWarning? _distance(
      double d, double nearest, double slack, DateTime time) {
    _farSince = nearest > driftM + slack ? _farSince ?? time : null;
    _veryFarSince = d > offM + slack ? _veryFarSince ?? time : null;

    // A fix that gets worse is no proof of being back once you were clearly off.
    final near = _level == 2 ? driftM : driftM + slack;
    _nearSince = d <= near ? _nearSince ?? time : null;

    if (_level > 0 &&
        (d <= clearM || _held(_nearSince, softClear, time))) {
      _level = 0;
      return _silent ? null : TrailWarning.backOnTrail;
    }
    if (_level < 2 && _held(_veryFarSince, offHold, time)) {
      _level = 2;
      _silent = false;
      return _warn(TrailWarning.offTrail, d, time);
    }
    if (_level < 1 && _held(_farSince, driftHold, time)) {
      _level = 1;
      // Hovering around the limit: one nudge a minute is enough.
      _silent = _lastNudge != null &&
          time.difference(_lastNudge!) < nudgeGap;
      if (_silent) return null;
      _lastNudge = time;
      return _warn(TrailWarning.drifting, d, time);
    }
    if (_level == 2 &&
        _farSince != null &&
        time.difference(_lastWarning!) >= repeatEvery) {
      final closer = d <= _lastWarningM - approachM;
      _warn(TrailWarning.offTrail, d, time);
      return closer ? null : TrailWarning.offTrail;
    }
    return null;
  }

  static bool _held(DateTime? since, Duration hold, DateTime time) =>
      since != null && time.difference(since) >= hold;

  TrailWarning _warn(TrailWarning w, double d, DateTime time) {
    _lastWarning = time;
    _lastWarningM = d;
    return w;
  }

  TrailWarning? _direction(double remaining, double shortest, DateTime time) {
    final last = _lastTime;
    // Faster than anyone walks = the position moved to another part of the
    // trail, which says nothing about your direction.
    final maxStep = last == null
        ? 0.0
        : 25 + 3 * time.difference(last).inMilliseconds / 1000;
    final jumped = last == null ||
        (remaining - _lastRemaining!).abs() > maxStep;
    _lastTime = time;
    _lastRemaining = remaining;
    if (jumped || _level > 0) {
      _minRemaining = remaining;
      _minShortest = shortest;
      _shortest = shortest;
      _shortestTime = time;
      _wrongAt = null;
      return null;
    }
    final waited = time.difference(_shortestTime!);
    if (shortest <= _shortest + 25 + 3 * waited.inMilliseconds / 1000) {
      _shortest = shortest;
      _shortestTime = time;
    } else if (waited >= _shortestHold) {
      // The nearer part of the trail really is behind you: start afresh.
      _shortest = shortest;
      _shortestTime = time;
      _minShortest = shortest;
      _minRemaining = remaining;
    } else {
      return null;
    }
    _minRemaining = math.min(_minRemaining, remaining);
    _minShortest = math.min(_minShortest, shortest);

    final warnedAt = _wrongAt;
    if (warnedAt != null) {
      if (remaining <= warnedAt - 20) {
        _wrongAt = null;
        _minRemaining = remaining;
        _minShortest = shortest;
      } else if (remaining >= warnedAt + wrongWayRepeatM) {
        _wrongAt = remaining;
        return TrailWarning.wrongWay;
      }
      return null;
    }
    if (remaining - _minRemaining >= wrongWayM &&
        shortest - _minShortest >= wrongWayM) {
      _wrongAt = remaining;
      return TrailWarning.wrongWay;
    }
    return null;
  }

  /// The goal changed (To start / To end): judge direction afresh.
  void turnAround() {
    _lastTime = null;
    _wrongAt = null;
  }
}
