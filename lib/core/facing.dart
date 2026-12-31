import 'angles.dart';
import 'geo.dart';

/// Where "the way you face" comes from.
enum FacingFrom {
  /// The compass, and it says it is fine.
  compass,

  /// The compass is not reliable; this is the direction you walk in.
  walking,

  /// The compass is only roughly right and you are not walking.
  roughCompass,
}

/// A compass reading this good (degrees) may turn the arrow.
const compassSureDeg = 30.0;

/// Beyond this it could point anywhere: show no arrow.
const compassRoughDeg = 60.0;

/// The way the phone faces, in degrees from true north, or null when nothing
/// can be trusted. A confident arrow the wrong way is worse than none.
({double deg, FacingFrom from})? facing({
  double? compassDeg,
  double? compassErrorDeg,
  double? walkingDeg,
}) {
  final error = compassErrorDeg ?? compassSureDeg;
  if (compassDeg != null && error <= compassSureDeg) {
    return (deg: compassDeg, from: FacingFrom.compass);
  }
  if (walkingDeg != null) return (deg: walkingDeg, from: FacingFrom.walking);
  if (compassDeg != null && error <= compassRoughDeg) {
    return (deg: compassDeg, from: FacingFrom.roughCompass);
  }
  return null;
}

/// The direction you walk in, from the GPS. Known only while you really walk:
/// at low speed the reading is noise.
class WalkingDirection {
  static const minSpeedMps = 0.8;
  static const _maxErrorDeg = 30.0;
  static const _needed = 3;
  static const _keep = Duration(seconds: 4);

  double? _deg;
  int _good = 0;
  DateTime? _at;

  void add(TrackPoint p) {
    final last = _at;
    if (last != null && p.time.difference(last) > _keep) _reset();
    final h = p.headingDeg;
    // The plugin reports exactly 0 when the phone gave no direction.
    if (h == null ||
        h == 0 ||
        (p.speedMps ?? 0) < minSpeedMps ||
        (p.headingErrorDeg ?? 0) > _maxErrorDeg) {
      return;
    }
    _deg = smoothAngle(_deg, h, 0.5);
    _at = p.time;
    _good++;
  }

  double? at(DateTime now) =>
      _good >= _needed && now.difference(_at!) <= _keep ? _deg : null;

  void _reset() {
    _deg = null;
    _good = 0;
    _at = null;
  }
}
