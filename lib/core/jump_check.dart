import 'dart:math' as math;

import 'geo.dart';

/// Holds back positions that jump where nobody could have walked.
///
/// Between houses the GPS can land 15 to 30 m away within a second, stay there
/// for half a minute and still claim 3 m (walk of 2027-01-02). The speed is
/// measured separately and stays right, so it gives the jump away.
///
/// Nothing is thrown away on a guess: what comes after a jump is kept aside.
/// If the position comes back to where you can have walked since, it was a
/// stray and is left out. If it does not within [maxHold] or [maxCutM], you
/// may really be there, and everything is handed over as it came.
///
/// For the recorded line only. Warnings use every position: a check like this
/// must never make them later.
class JumpCheck {
  JumpCheck({this.maxHold = const Duration(seconds: 50), this.reach = 1.5});

  final Duration maxHold;

  /// The phone reads slow walking too low. On ten recorded walks 40 to 50 s
  /// with 1.2 to 1.5 gave nearly the same line; less missed the long stray.
  final double reach;

  /// This much further than the speed explains is a jump.
  static const jumpM = 5.0;

  /// This close to where you should be is being back.
  static const backM = 6.0;

  /// Walked further than this since the jump: everything is kept, stray or
  /// not. A bend of the path must never be cut off.
  static const maxCutM = 20.0;

  /// After a longer silence the speed says nothing about the way between.
  static const _maxStep = Duration(seconds: 3);
  static const _walkingMps = 0.5;

  TrackPoint? _last;
  TrackPoint? _expected;

  /// The last position before the jump, and metres walked since.
  TrackPoint? _good;
  double _walkedM = 0;
  DateTime? _since;
  final List<TrackPoint> _held = [];

  bool get holding => _since != null;

  /// Where you should be while the GPS strays, as uncertain as it is far from
  /// what the GPS says; null while all is well.
  TrackPoint? get expected => _expected;

  /// The positions to use now: none while a jump is being watched, otherwise
  /// [p], after the ones held back if they were right.
  List<TrackPoint> add(TrackPoint p) {
    final last = _last;
    _last = p;
    if (last == null) return [p];
    final dt = p.time.difference(last.time);
    if (dt <= Duration.zero || dt > _maxStep) return [...flush(), p];

    if (!holding) {
      final a = last.speedMps, b = p.speedMps;
      if (a == null || b == null || maxHold <= Duration.zero) return [p];
      final reach = math.max(a, b) * dt.inMilliseconds / 1000;
      if (distanceBetween(last, p) <= reach + jumpM) return [p];
      _since = last.time;
      _good = last;
      _walkedM = 0;
      _expected = last;
    }

    final v = p.speedMps ?? 0;
    if (v >= _walkingMps) _walkedM += v * dt.inMilliseconds / 1000;
    final at = _walkOn(_expected!, p, dt);
    final apart = distanceBetween(at, p);
    // The direction is often wrong when you have just set off, so being
    // within walking distance counts as well.
    if (apart < backM ||
        distanceBetween(_good!, p) < backM + reach * _walkedM) {
      _clear();
      return [p];
    }
    _held.add(p);
    if (_walkedM > maxCutM || p.time.difference(_since!) > maxHold) {
      return flush();
    }
    _expected = TrackPoint(
      lat: at.lat,
      lon: at.lon,
      accuracyM: math.max(p.accuracyM, apart),
      altitudeM: p.altitudeM,
      speedMps: p.speedMps,
      headingDeg: p.headingDeg,
      headingErrorDeg: p.headingErrorDeg,
      time: p.time,
    );
    return const [];
  }

  /// Give back what is held, for when there is no time to wait and see.
  List<TrackPoint> flush() {
    final held = List.of(_held);
    _clear();
    return held;
  }

  void reset() {
    _clear();
    _last = null;
  }

  void _clear() {
    _held.clear();
    _since = null;
    _expected = null;
    _good = null;
  }

  static TrackPoint _walkOn(TrackPoint from, TrackPoint by, Duration dt) {
    final v = by.speedMps ?? 0, h = by.headingDeg ?? 0;
    // Exactly 0 = no direction from the phone.
    if (v < _walkingMps || h == 0) return from;
    final d = v * dt.inMilliseconds / 1000, r = h * math.pi / 180;
    return TrackPoint(
      lat: from.lat + d * math.cos(r) / 111195,
      lon: from.lon +
          d * math.sin(r) / (111195 * math.cos(from.lat * math.pi / 180)),
      accuracyM: by.accuracyM,
      time: by.time,
    );
  }
}
