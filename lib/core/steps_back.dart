import 'geo.dart';

/// The way you came since you left the trail.
///
/// Off the trail, the straight line back can run through a building, a wall or
/// over a cliff. The ground you just walked is known to be walkable, so the
/// arrow leads back along it, unless that has become a long detour or you are
/// clearly on your way back to the trail by another road.
class StepsBack {
  static const _spacingM = 3.0;

  /// Passing this close to an earlier step cuts the loop in between: also
  /// what shortens the line as you walk back along it.
  static const _closeM = 8.0;
  static const _aheadM = 12.0;

  /// Longer than this, and than [_detour] times the straight line: give up on
  /// it until you have been back on the trail.
  static const _longM = 150.0;
  static const _detour = 3.0;

  /// This much closer to the trail without walking back = another road.
  static const _otherRoadM = 8.0;

  final List<TrackPoint> _steps = [];

  /// The furthest from the trail, and how long the way back was there.
  double _farM = 0;
  double _farLengthM = 0;

  /// From the trail to where you are; empty when not in use.
  List<TrackPoint> get steps => List.unmodifiable(_steps);

  void clear() {
    _steps.clear();
    _lastMe = null;
  }

  /// Between two positions further apart than this nobody saw you walk.
  static const _jumpM = 25.0;
  static const _gapM = 12.0;
  static const _gap = Duration(seconds: 10);
  TrackPoint? _lastMe;

  bool _missedSome(TrackPoint me) {
    final last = _lastMe;
    _lastMe = me;
    if (last == null) return false;
    final d = distanceBetween(last, me);
    return d > _jumpM || (d > _gapM && me.time.difference(last.time) > _gap);
  }

  /// On the trail, at [spot]: steps are counted from here. [me]: where the
  /// GPS puts you.
  void onTrail(TrackPoint spot, TrackPoint me) {
    _lastMe = me;
    _steps
      ..clear()
      ..add(spot);
    _farM = _farLengthM = 0;
  }

  /// Off the trail at [me], [straightM] from it.
  void offTrail(TrackPoint me, double straightM) {
    if (_missedSome(me)) _steps.clear();
    if (_steps.isEmpty) return;
    var after = distanceBetween(_steps.last, me);
    // The earliest step that is close again, with a real loop after it.
    final toEnd = List<double>.filled(_steps.length, after);
    for (var i = _steps.length - 2; i >= 0; i--) {
      after += distanceBetween(_steps[i], _steps[i + 1]);
      toEnd[i] = after;
    }
    for (var i = 0; i < _steps.length - 1; i++) {
      final d = distanceBetween(_steps[i], me);
      if (d <= _closeM && toEnd[i] >= d + _closeM) {
        _steps.removeRange(i + 1, _steps.length);
        break;
      }
    }
    if (distanceBetween(_steps.last, me) >= _spacingM) _steps.add(me);
    final length = lengthM;
    if (straightM > _farM || length < _farLengthM) {
      _farM = straightM;
      _farLengthM = length;
    }
    if (straightM <= _farM - _otherRoadM ||
        (length > _longM && length > _detour * straightM)) {
      _steps.clear();
    }
  }

  double get lengthM {
    var sum = 0.0;
    for (var i = 1; i < _steps.length; i++) {
      sum += distanceBetween(_steps[i - 1], _steps[i]);
    }
    return sum;
  }

  /// Where the arrow should point from [me]: a little way back along the
  /// steps. Null when there are none.
  TrackPoint? aim(TrackPoint me) {
    if (_steps.isEmpty) return null;
    var from = me, walked = 0.0;
    for (final s in _steps.reversed) {
      walked += distanceBetween(from, s);
      if (walked >= _aheadM) return s;
      from = s;
    }
    return _steps.first;
  }
}
