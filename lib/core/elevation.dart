import 'dart:math' as math;

import 'geo.dart';
import 'route.dart';

/// Climb/descent summary of a trail.
class ElevationStats {
  const ElevationStats({
    required this.gainM,
    required this.lossM,
    required this.maxM,
    required this.minM,
  });
  final double gainM;
  final double lossM;
  final double? maxM;
  final double? minM;

  static const empty =
      ElevationStats(gainM: 0, lossM: 0, maxM: null, minM: null);
}

class ProfilePoint {
  const ProfilePoint(this.distanceM, this.altitudeM);
  final double distanceM;
  final double altitudeM;
}

/// Altitudes along the trail with GPS glitches removed.
///
/// A phone's GPS altitude can jump by 30-100 m for up to a minute while the
/// position stays right (seen on a real walk: 169 m -> 273 m in 6 s, standing
/// still). A reading is dropped when it is more than [maxOffM] away from the
/// median of the trail [halfWindowM] either side. Steady slopes, however
/// steep, sit on their own median and are kept.
List<ProfilePoint> _despiked(List<ProfilePoint> raw,
    {double halfWindowM = 75, double maxOffM = 12}) {
  final out = <ProfilePoint>[];
  var lo = 0;
  var hi = 0;
  for (final p in raw) {
    while (hi < raw.length && raw[hi].distanceM <= p.distanceM + halfWindowM) {
      hi++;
    }
    while (raw[lo].distanceM < p.distanceM - halfWindowM) {
      lo++;
    }
    final window = [for (var k = lo; k < hi; k++) raw[k].altitudeM]..sort();
    final mid = window.length ~/ 2;
    final median = window.length.isOdd
        ? window[mid]
        : (window[mid - 1] + window[mid]) / 2;
    if ((p.altitudeM - median).abs() <= maxOffM) out.add(p);
  }
  return out.isEmpty ? raw : out;
}

/// Glitch-free altitude smoothed over [windowM] metres of walking (GPS
/// altitude also wanders a few metres up and down on flat ground).
///
/// Each value is read off a straight line fitted to its neighbours. A plain
/// average would lag at both ends of the trail, where neighbours exist on
/// one side only, and show a 10 % climb as 7 %.
///
/// Each side of a part that was not recorded is smoothed on its own.
List<ProfilePoint> _smoothed(List<TrackPoint> pts) {
  var from = 0.0;
  final out = <ProfilePoint>[];
  for (final part in splitAtGaps(pts)) {
    for (final p in _smoothedPart(part)) {
      out.add(ProfilePoint(from + p.distanceM, p.altitudeM));
    }
    from += trailDistance(part);
  }
  return out;
}

List<ProfilePoint> _smoothedPart(List<TrackPoint> pts, {double windowM = 60}) {
  final all = <ProfilePoint>[];
  var d = 0.0;
  TrackPoint? prev;
  for (final p in pts) {
    if (prev != null) d += distanceBetween(prev, p);
    prev = p;
    final a = p.altitudeM;
    if (a != null) all.add(ProfilePoint(d, a));
  }
  if (all.isEmpty) return const [];
  final raw = _despiked(all);
  final out = <ProfilePoint>[];
  var lo = 0;
  var hi = 0;
  for (final p in raw) {
    final c = p.distanceM;
    while (hi < raw.length && raw[hi].distanceM <= c + windowM / 2) {
      hi++;
    }
    while (raw[lo].distanceM < c - windowM / 2) {
      lo++;
    }
    final n = hi - lo;
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    for (var k = lo; k < hi; k++) {
      final x = raw[k].distanceM - c;
      final y = raw[k].altitudeM;
      sx += x;
      sy += y;
      sxx += x * x;
      sxy += x * y;
    }
    final det = n * sxx - sx * sx;
    // Too few or too bunched neighbours for a slope: plain average.
    final fitted = n < 4 || det < 1 ? sy / n : (sy * sxx - sx * sxy) / det;
    out.add(ProfilePoint(c, fitted));
  }
  return out;
}

/// The trail with its altitudes corrected by real [ground] heights (one per
/// point, null = unknown).
///
/// GPS altitude wanders by about 10 m, so inside [trustM] the ground wins.
/// Beyond that the GPS keeps the rest of the difference: the height file is
/// too coarse for sharp summits (it cuts them by 10-100 m) and knows no
/// bridges.
List<TrackPoint> groundCorrected(List<TrackPoint> pts, List<double?> ground,
    {double trustM = 12}) {
  assert(pts.length == ground.length);
  if (ground.every((g) => g == null)) return pts;
  // GPS minus ground along the trail, without glitches and jitter.
  final gap = <ProfilePoint>[];
  var d = 0.0;
  final at = <double>[];
  for (var i = 0; i < pts.length; i++) {
    if (i > 0) d += distanceBetween(pts[i - 1], pts[i]);
    at.add(d);
    final a = pts[i].altitudeM, g = ground[i];
    if (a != null && g != null) gap.add(ProfilePoint(d, a - g));
  }
  final clean = gap.isEmpty ? gap : _despiked(gap);
  final out = <TrackPoint>[];
  var lo = 0, hi = 0;
  for (var i = 0; i < pts.length; i++) {
    final g = ground[i];
    if (g == null) {
      out.add(pts[i]);
      continue;
    }
    while (hi < clean.length && clean[hi].distanceM <= at[i] + 30) {
      hi++;
    }
    while (lo < hi && clean[lo].distanceM < at[i] - 30) {
      lo++;
    }
    var extra = 0.0;
    if (hi > lo) {
      final near = [for (var k = lo; k < hi; k++) clean[k].altitudeM]..sort();
      final m = near[near.length ~/ 2];
      extra = m > trustM
          ? m - trustM
          : m < -trustM
              ? m + trustM
              : 0;
    }
    out.add(pts[i].withAltitude(g + extra));
  }
  return out;
}

/// Total climb and descent, measured from each low point to the next high
/// point and back. Swings smaller than [thresholdM] are GPS wander, not
/// hills, and are ignored; bigger ones count in full.
///
/// What was not recorded (perhaps a cable car) is not climbed.
ElevationStats elevationStats(List<TrackPoint> pts, {double thresholdM = 5}) {
  final parts = [
    for (final part in splitAtGaps(pts))
      _statsOfPart(part, thresholdM: thresholdM),
  ];
  double? pick(Iterable<double?> all, double Function(double, double) f) =>
      all.nonNulls.fold<double?>(null, (a, b) => a == null ? b : f(a, b));
  return ElevationStats(
    gainM: parts.fold(0, (a, p) => a + p.gainM),
    lossM: parts.fold(0, (a, p) => a + p.lossM),
    maxM: pick(parts.map((p) => p.maxM), math.max),
    minM: pick(parts.map((p) => p.minM), math.min),
  );
}

ElevationStats _statsOfPart(List<TrackPoint> pts, {double thresholdM = 5}) {
  final s = _smoothed(pts);
  if (s.isEmpty) return ElevationStats.empty;
  var gain = 0.0, loss = 0.0;
  var maxA = s.first.altitudeM, minA = maxA;
  // Lowest and highest since the last confirmed turn.
  var low = maxA, high = maxA;
  var direction = 0; // +1 climbing, -1 descending, 0 not known yet
  for (final p in s) {
    final a = p.altitudeM;
    maxA = math.max(maxA, a);
    minA = math.min(minA, a);
    if (direction >= 0) high = math.max(high, a);
    if (direction <= 0) low = math.min(low, a);
    if (direction >= 0 && high - a >= thresholdM) {
      if (direction > 0) gain += high - low;
      direction = -1;
      low = a;
    } else if (direction <= 0 && a - low >= thresholdM) {
      if (direction < 0) loss += high - low;
      direction = 1;
      high = a;
    }
  }
  if (direction > 0) gain += high - low;
  if (direction < 0) loss += high - low;
  return ElevationStats(gainM: gain, lossM: loss, maxM: maxA, minM: minA);
}

/// Distance-vs-altitude points for the chart, at most [maxSamples] (+ end).
List<ProfilePoint> elevationProfile(List<TrackPoint> pts,
    {int maxSamples = 200}) {
  final s = _smoothed(pts);
  if (s.length <= maxSamples) return s;
  final step = (s.length - 1) / maxSamples;
  return [for (var k = 0; k <= maxSamples; k++) s[(k * step).round()]];
}

/// Slope over the last [overM] metres walked, in percent (+ = uphill).
/// Null until at least 20 m with altitude has been walked.
double? currentGrade(List<TrackPoint> pts, {double overM = 50}) {
  // Only the recent trail matters; this runs on every screen update.
  final s = _smoothed(_tail(pts, overM + 150));
  if (s.length < 2) return null;
  final end = s.last;
  var i = s.length - 1;
  while (i > 0 && end.distanceM - s[i].distanceM < overM) {
    i--;
  }
  final run = end.distanceM - s[i].distanceM;
  if (run < 20) return null;
  return (end.altitudeM - s[i].altitudeM) / run * 100;
}

/// Altitude to show live: the end of the glitch-free, smoothed trail.
/// Falls back to null when no altitude has been recorded yet.
double? currentAltitude(List<TrackPoint> pts) {
  final s = _smoothed(_tail(pts, 150));
  return s.isEmpty ? null : s.last.altitudeM;
}

/// The last [metres] of the trail.
List<TrackPoint> _tail(List<TrackPoint> pts, double metres) {
  var d = 0.0;
  var i = pts.length - 1;
  while (i > 0 && d < metres) {
    d += distanceBetween(pts[i - 1], pts[i]);
    i--;
  }
  return i <= 0 ? pts : pts.sublist(i);
}

enum Slope { uphill, downhill, flat }

Slope gradeLabel(double gradePct) => gradePct > 3
    ? Slope.uphill
    : gradePct < -3
        ? Slope.downhill
        : Slope.flat;
