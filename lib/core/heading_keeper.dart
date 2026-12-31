import 'facing.dart';
import 'trail_guide.dart' show relativeAngle;

/// Keeps the direction while the compass is disturbed.
///
/// The gyroscope feels every turn of the phone and no magnet can bend it, but
/// it does not know where north is. So north is learned while the compass is
/// good (or from the way you walk), and the gyroscope carries it on through a
/// disturbed spot. Its own drift makes it less sure by the minute.
class HeadingKeeper {
  static const _driftDegPerMin = 10.0;
  static const _walkingErrorDeg = 25.0;

  /// A "good" compass that suddenly says something else must keep saying it
  /// this long.
  static const _jumpDeg = 40.0;
  static const _jumpHold = Duration(seconds: 2);

  final _check = CompassCheck();

  /// True north minus the gyroscope's own zero.
  double? _north;
  double _northError = 0;
  Duration _northAt = Duration.zero;
  Duration? _jumpSince;

  double? _compass;
  double? _turn;
  bool _good = false;

  /// The compass keeps disagreeing with the way you walk.
  bool get suspect => _check.suspect;

  /// A reading: compass direction and error, and the gyroscope's direction
  /// from its own zero. Returns what to use.
  (double?, double?) add(
      double? compass, double? error, double? turn, Duration at) {
    _compass = compass;
    _turn = turn;
    _good =
        compass != null && (error ?? 0) <= compassSureDeg && !_check.suspect;
    final bad = _check.suspect && (error ?? 0) < compassRoughDeg
        ? compassRoughDeg
        : error;
    if (turn == null) return (compass, bad);

    if (_good) {
      final kept = _keptError(at);
      final apart = _north == null
          ? 0.0
          : relativeAngle(compass!, turn + _north!);
      if (_north != null &&
          kept <= compassSureDeg &&
          apart.abs() > _jumpDeg &&
          at - (_jumpSince ??= at) < _jumpHold) {
        return (_wrap(turn + _north!), kept);
      }
      _north = _north == null || apart.abs() > _jumpDeg
          ? compass! - turn
          : _north! + 0.1 * apart;
      _jumpSince = null;
      _northError = error ?? 15;
      _northAt = at;
      return (_wrap(turn + _north!), _northError);
    }
    _jumpSince = null;
    if (_north == null) return (compass, bad);
    final kept = _keptError(at);
    return kept > compassRoughDeg
        ? (compass, bad)
        : (_wrap(turn + _north!), kept);
  }

  /// Once per position while you walk, holding the phone in front of you.
  void walking(double deg, Duration at) {
    final was = _check.suspect;
    _check.add(compassDeg: _compass, walkingDeg: deg);
    // What it learned came from a compass that turned out to be wrong.
    if (!was && _check.suspect) _north = null;
    final turn = _turn;
    if (turn == null || (_good && !_check.suspect)) return;
    _north = _north == null
        ? deg - turn
        : _north! + 0.3 * relativeAngle(deg, turn + _north!);
    _northError = _walkingErrorDeg;
    _northAt = at;
  }

  double _keptError(Duration at) =>
      _northError + _driftDegPerMin * (at - _northAt).inMilliseconds / 60000;

  static double _wrap(double d) => d % 360;
}
