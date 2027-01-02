import 'dart:math' as math;

import 'geo.dart';
import 'trail_alarm.dart';

/// Where you are relative to a trail you are following.
class TrailPosition {
  const TrailPosition({
    required this.offTrailM,
    required this.alongM,
    required this.progress,
    required this.segment,
  });

  /// Shortest distance from you to the trail line.
  final double offTrailM;

  /// Distance from the trail's first point to your nearest spot on it.
  final double alongM;

  /// alongM / total length (0 = start, 1 = end).
  final double progress;

  /// Index of the nearest segment.
  final int segment;
}

/// Measures your position against a trail (follow-back / follow-saved).
/// Uses a local flat projection: exact enough for walks of tens of km.
class TrailGuide {
  TrailGuide(this.trail)
      : assert(trail.length >= 2),
        _lat0 = trail.first.lat,
        _cos = math.cos(trail.first.lat * math.pi / 180) {
    _xy = [for (final p in trail) _toXY(p.lat, p.lon)];
    _cum = [0];
    for (var i = 1; i < _xy.length; i++) {
      _cum.add(_cum.last + _dist(_xy[i - 1], _xy[i]));
    }
  }

  final List<TrackPoint> trail;
  final double _lat0;
  final double _cos;
  late final List<(double, double)> _xy;
  late final List<double> _cum;

  static const _m = 111195.0;

  (double, double) _toXY(double lat, double lon) =>
      ((lon - trail.first.lon) * _m * _cos, (lat - _lat0) * _m);

  static double _dist((double, double) a, (double, double) b) =>
      math.sqrt(math.pow(a.$1 - b.$1, 2) + math.pow(a.$2 - b.$2, 2));

  double get lengthM => _cum.last;

  /// Parts of the trail that were not recorded, in metres from its start. The
  /// straight line there is only a guess.
  late final List<({double fromM, double toM})> gaps = [
    for (var i = 1; i < trail.length; i++)
      if (trail[i].gap) (fromM: _cum[i - 1], toM: _cum[i]),
  ];

  /// The unrecorded part you are in.
  ({double fromM, double toM})? gapAt(double alongM) {
    for (final g in gaps) {
      if (alongM >= g.fromM && alongM <= g.toM) return g;
    }
    return null;
  }

  /// The marks come a few seconds after the trail begins to stray.
  static const _aroundStreetM = 25.0;

  /// Metres from the start of every point recorded on a held direction.
  late final List<double> _street = [
    for (var i = 0; i < trail.length; i++)
      if (trail[i].street) _cum[i],
  ];

  /// Near a part where the phone held the direction to the street: the line
  /// itself may be 30 m from where you walked.
  bool streetAt(double alongM) =>
      _street.any((m) => (m - alongM).abs() <= _aroundStreetM);

  /// Your nearest spot on the trail.
  ///
  /// [near]: where you were a moment ago. A trail often passes the same place
  /// twice; staying on the part you were already on keeps "distance left" and
  /// the arrow from flipping between the two. Another part takes over once it
  /// is clearly closer.
  TrailPosition locate(TrackPoint p, {TrailPosition? near}) {
    final q = _toXY(p.lat, p.lon);
    if (near == null) return _nearest(q, 0, lengthM);
    final local = _nearest(q, near.alongM - _localM, near.alongM + _localM);
    if (local.offTrailM <= _switchM) return local; // nothing can beat it
    final best = _nearest(q, 0, lengthM);
    return local.offTrailM <= best.offTrailM + _switchM ? local : best;
  }

  static const _localM = 100.0;
  static const _switchM = 10.0;

  TrailPosition _nearest((double, double) q, double fromM, double toM) {
    var best = double.infinity;
    var bestAlong = 0.0;
    var bestSeg = 0;
    for (var i = 0; i < _xy.length - 1; i++) {
      if (_cum[i + 1] < fromM || _cum[i] > toM) continue;
      final (d, along) = _toSegment(q, i);
      if (d < best) {
        best = d;
        bestSeg = i;
        bestAlong = along;
      }
    }
    return TrailPosition(
      offTrailM: best,
      alongM: bestAlong,
      progress: lengthM == 0 ? 0 : bestAlong / lengthM,
      segment: bestSeg,
    );
  }

  /// (distance to segment [i], distance along the trail of the nearest spot).
  (double, double) _toSegment((double, double) q, int i) {
    final a = _xy[i], b = _xy[i + 1];
    final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
    final len2 = dx * dx + dy * dy;
    var t = len2 == 0 ? 0.0 : ((q.$1 - a.$1) * dx + (q.$2 - a.$2) * dy) / len2;
    t = t.clamp(0.0, 1.0);
    final d = _dist(q, (a.$1 + t * dx, a.$2 + t * dy));
    return (d, _cum[i] + t * math.sqrt(len2));
  }

  /// Shortest distance left over every part of the trail that passes about as
  /// close to you as [pos] does. On an out-and-back trail this is the part
  /// that is nearer to the goal.
  double shortestRemainingM(TrackPoint p, TrailPosition pos,
      {required bool towardStart, double marginM = 15}) {
    final q = _toXY(p.lat, p.lon);
    var best = remainingM(pos, towardStart: towardStart);
    for (var i = 0; i < _xy.length - 1; i++) {
      final (d, along) = _toSegment(q, i);
      if (d > pos.offTrailM + marginM) continue;
      best = math.min(best, towardStart ? along : lengthM - along);
    }
    return best;
  }

  /// Index of the segment [alongM] metres from the trail's start.
  int segmentAt(double alongM) {
    var i = 0;
    while (i < _cum.length - 2 && _cum[i + 1] < alongM) {
      i++;
    }
    return i;
  }

  /// Being on the trail, [alongM] metres from its start.
  TrailPosition at(double alongM) => TrailPosition(
        offTrailM: 0,
        alongM: alongM,
        progress: lengthM == 0 ? 0 : alongM / lengthM,
        segment: segmentAt(alongM),
      );

  /// The point [alongM] metres from the trail's start (clamped to the ends).
  TrackPoint pointAtAlong(double alongM) {
    if (alongM <= 0) return trail.first;
    if (alongM >= lengthM) return trail.last;
    final i = segmentAt(alongM);
    final segLen = _cum[i + 1] - _cum[i];
    final t = segLen == 0 ? 0.0 : (alongM - _cum[i]) / segLen;
    final a = trail[i], b = trail[i + 1];
    return TrackPoint(
      lat: a.lat + (b.lat - a.lat) * t,
      lon: a.lon + (b.lon - a.lon) * t,
      accuracyM: 0,
      time: a.time,
    );
  }

  /// Where the guidance arrow should point: up to [aheadM] further along the
  /// trail toward the start or the end — follow the path you came by
  /// rather than a straight line through unknown terrain. The further you are
  /// from the trail, the more it points straight back at it: "further along"
  /// while 46 m off sent the arrow 35 degrees past it (2026-12-31).
  TrackPoint aimPoint(TrailPosition pos,
          {required bool towardStart, double aheadM = 30}) =>
      switch (aheadM *
          ((_straightBackM +
                      (streetAt(pos.alongM) ? TrailAlarm.streetM : 0) -
                      pos.offTrailM) /
                  (_straightBackM - _besideM))
              .clamp(0.0, 1.0)) {
        final m =>
          pointAtAlong(towardStart ? pos.alongM - m : pos.alongM + m),
      };

  /// Up to here it may just be a GPS offset or a path beside the trail.
  static const _besideM = 15.0;
  static const _straightBackM = 30.0;

  /// Distance still to walk along the trail to the start or the end.
  double remainingM(TrailPosition pos, {required bool towardStart}) =>
      towardStart ? pos.alongM : lengthM - pos.alongM;
}

/// Compass bearing from [a] to [b], degrees clockwise from north (0-360).
double bearingDeg(TrackPoint a, TrackPoint b) {
  final f1 = a.lat * math.pi / 180, f2 = b.lat * math.pi / 180;
  final dl = (b.lon - a.lon) * math.pi / 180;
  final y = math.sin(dl) * math.cos(f2);
  final x = math.cos(f1) * math.sin(f2) -
      math.sin(f1) * math.cos(f2) * math.cos(dl);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// How far to turn from where you face to the target, -180..180
/// (negative = turn left).
double relativeAngle(double targetBearing, double facingDeg) {
  var d = (targetBearing - facingDeg) % 360;
  if (d > 180) d -= 360;
  if (d < -180) d += 360;
  return d;
}
