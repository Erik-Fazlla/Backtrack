import 'dart:math' as math;

import 'geo.dart';

/// Simple Kalman filter for GPS positions.
///
/// Each fix is blended with the current estimate, weighted by its reported
/// accuracy. Between fixes the uncertainty grows by how far a person could
/// have moved ([processNoiseMps]). Result: jitter while walking is smoothed
/// away, but real turns are followed within a few metres.
///
/// While you walk, the estimate first moves along by the GPS chip's own speed
/// and direction, which it measures separately from the position. On real
/// walks with added error that is 10-20 % closer where reception is poor, and
/// the dot no longer trails behind you.
class PositionSmoother {
  PositionSmoother({this.processNoiseMps = 3});

  final double processNoiseMps;

  /// The same once speed and direction are known.
  static const _walkingNoiseMps = 1.5;
  static const _maxCourseErrorDeg = 30.0;

  /// How far the positions keep lying to one side of the estimate (metres
  /// north, east). Large = the speed or direction is wrong: ignore it.
  double _biasN = 0;
  double _biasE = 0;

  double? _lat;
  double? _lon;
  double _varianceM2 = 0;
  DateTime? _time;

  TrackPoint update(TrackPoint raw) {
    final acc = raw.accuracyM < 1 ? 1.0 : raw.accuracyM;
    if (_lat == null) {
      _lat = raw.lat;
      _lon = raw.lon;
      _varianceM2 = acc * acc;
      _time = raw.time;
      return raw;
    }
    final dt = raw.time.difference(_time!).inMilliseconds / 1000;
    if (dt > 0) {
      final v = raw.speedMps ?? 0, h = raw.headingDeg ?? 0;
      // Exactly 0 = no direction from the phone.
      final misled = math.sqrt(_biasN * _biasN + _biasE * _biasE) >
          math.max(5, 0.7 * acc);
      final walking = v >= 0.5 &&
          v <= 15 &&
          h != 0 &&
          (raw.headingErrorDeg ?? 0) <= _maxCourseErrorDeg &&
          dt <= 3 &&
          !misled;
      if (walking) {
        final north = v * dt * math.cos(h * math.pi / 180);
        final east = v * dt * math.sin(h * math.pi / 180);
        _lat = _lat! + north / 111195;
        _lon = _lon! + east / (111195 * math.cos(_lat! * math.pi / 180));
      }
      final q = walking ? _walkingNoiseMps : processNoiseMps;
      _varianceM2 += dt * q * q;
      _time = raw.time;
    }
    final cos = math.cos(_lat! * math.pi / 180);
    _biasN += 0.2 * ((raw.lat - _lat!) * 111195 - _biasN);
    _biasE += 0.2 * ((raw.lon - _lon!) * 111195 * cos - _biasE);
    final k = _varianceM2 / (_varianceM2 + acc * acc);
    _lat = _lat! + k * (raw.lat - _lat!);
    _lon = _lon! + k * (raw.lon - _lon!);
    _varianceM2 = (1 - k) * _varianceM2;
    return TrackPoint(
      lat: _lat!,
      lon: _lon!,
      accuracyM: raw.accuracyM,
      altitudeM: raw.altitudeM,
      speedMps: raw.speedMps,
      headingDeg: raw.headingDeg,
      headingErrorDeg: raw.headingErrorDeg,
      time: raw.time,
    );
  }

  void reset() {
    _lat = null;
    _lon = null;
    _time = null;
    _varianceM2 = 0;
    _biasN = _biasE = 0;
  }
}
