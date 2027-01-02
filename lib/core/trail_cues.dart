import 'dart:math' as math;

import 'geo.dart';
import 'path_matcher.dart';
import 'trail_guide.dart';

/// A place on the way worth speaking about.
class TrailCue {
  const TrailCue({
    required this.atM,
    required this.angleDeg,
    required this.say,
    required this.place,
  });

  /// Metres walked from where the way begins.
  final double atM;

  /// How far the trail turns here, negative = left; 0 where it runs on and
  /// another path leaves.
  final double angleDeg;

  /// "the trail goes left". Never "turn left": with the GPS some metres off,
  /// the walker must look before turning.
  final String say;
  final TrackPoint place;
}

/// Where to speak on [way], in walking order: at real junctions, and at clear
/// bends where the map shows no path at all. A bend in a path without any
/// other way to go needs no words, or nobody listens after an hour.
List<TrailCue> trailCues(List<TrackPoint> way, List<PathLine> paths,
    {List<Junction>? junctions}) {
  if (way.length < 2) return const [];
  final line = _Line(way);
  final n = line.lengthM;
  if (n < 50) return const [];
  final nodes = junctions ?? findJunctions(paths);
  final out = <TrailCue>[];

  final bends = <(double, double)>[];
  for (var s = 15.0; s < n - 20; s += 3) {
    final a = relativeAngle(line.bearing(s + 6, s + 26), line.bearing(s - 26, s - 6));
    if (a.abs() < 35) continue;
    final last = bends.lastOrNull;
    if (last != null && s - last.$1 < 25 && a.sign == last.$2.sign) {
      if (a.abs() > last.$2.abs()) bends.last = (s, a);
    } else {
      bends.add((s, a));
    }
  }
  final taken = <double>[];
  for (final (s, a) in bends) {
    if (line.guessed(s)) continue;
    // The GPS draws such a bend into a straight street by itself.
    if (a.abs() < 50 && line.street(s)) continue;
    taken.add(s);
    final p = line.at(s);
    // The GPS can shift a sharp bend well away from its junction.
    final reach = a.abs() >= 50 ? 30 : 18;
    final choice = nodes.any((j) => distanceBetween(j.place, p) < reach);
    final unknown = a.abs() >= 50 && waysOut(p, paths, 15).isEmpty;
    if (!choice && !unknown) continue;
    out.add(TrailCue(
        atM: s, angleDeg: a, say: 'the trail ${turnWords(a)}', place: p));
  }

  for (final j in nodes) {
    for (final s in line.passes(j.place, 12)) {
      if (s < 20 || s > n - 20 || line.guessed(s)) continue;
      if (taken.any((t) => (t - s).abs() < 30)) continue;
      final side = _forkSide(j, line.bearing(s, s + 20), line.bearing(s, s - 20));
      if (side == null) continue;
      taken.add(s);
      out.add(TrailCue(
          atM: s, angleDeg: 0, say: 'paths split, $side', place: line.at(s)));
    }
  }
  return out..sort((a, b) => a.atM.compareTo(b.atM));
}

/// What to say where the trail runs on and another path leaves at an easy
/// angle; null when there is nothing to confuse it with.
String? _forkSide(Junction j, double ahead, double back) {
  final arms = [...j.arms]..sort((a, b) =>
      relativeAngle(a, ahead).abs().compareTo(relativeAngle(b, ahead).abs()));
  final mine = arms.first;
  if (relativeAngle(mine, ahead).abs() > 35) return null;
  final others = [
    for (final b in arms.skip(1))
      if (relativeAngle(b, back).abs() > 45 &&
          relativeAngle(b, mine).abs() < 65)
        relativeAngle(b, mine),
  ];
  if (others.isEmpty) return null;
  final left = others.any((d) => d < 0), right = others.any((d) => d > 0);
  return left && right ? 'go straight on' : 'keep ${left ? 'right' : 'left'}';
}

String turnWords(double deg) {
  final side = deg < 0 ? 'left' : 'right';
  return switch (deg.abs()) {
    >= 150 => 'turns back',
    >= 110 => 'goes sharp $side',
    >= 50 => 'goes $side',
    _ => 'goes slightly $side',
  };
}

/// Where mapped paths meet and three or more ways leave.
class Junction {
  const Junction(this.place, this.arms);
  final TrackPoint place;

  /// Compass directions of the ways out.
  final List<double> arms;
}

List<Junction> findJunctions(List<PathLine> paths) {
  final first = paths.firstOrNull?.points.firstOrNull;
  if (first == null) return const [];
  final flat = _Flat(first.$1, first.$2);
  final segs = <((double, double), (double, double), int)>[];
  final maybe = <(double, double)>[];
  for (final (n, l) in paths.indexed) {
    final q = [for (final (lat, lon) in l.points) flat.xy(lat, lon)];
    if (q.length < 2) continue;
    for (var i = 1; i < q.length; i++) {
      segs.add((q[i - 1], q[i], n));
    }
    maybe
      ..add(q.first)
      ..add(q.last);
  }
  for (var i = 0; i < segs.length; i++) {
    for (var j = i + 1; j < segs.length; j++) {
      if (segs[i].$3 == segs[j].$3) continue;
      final x = _crossing(segs[i].$1, segs[i].$2, segs[j].$1, segs[j].$2);
      if (x != null) maybe.add(x);
    }
  }
  final out = <Junction>[];
  for (final (x, y) in maybe) {
    final p = flat.point(x, y);
    if (out.any((j) => distanceBetween(j.place, p) < 8)) continue;
    final arms = waysOut(p, paths, 14, nearM: 4);
    if (arms.length >= 3) out.add(Junction(p, arms));
  }
  return out;
}

(double, double)? _crossing((double, double) a, (double, double) b,
    (double, double) c, (double, double) d) {
  final rx = b.$1 - a.$1, ry = b.$2 - a.$2;
  final sx = d.$1 - c.$1, sy = d.$2 - c.$2;
  final k = rx * sy - ry * sx;
  if (k.abs() < 1e-9) return null;
  final t = ((c.$1 - a.$1) * sy - (c.$2 - a.$2) * sx) / k;
  final u = ((c.$1 - a.$1) * ry - (c.$2 - a.$2) * rx) / k;
  if (t < 0 || t > 1 || u < 0 || u > 1) return null;
  return (a.$1 + t * rx, a.$2 + t * ry);
}

/// Compass directions in which mapped paths leave a circle of [r] metres round
/// [p], for paths that come within [nearM] of its middle inside it.
List<double> waysOut(TrackPoint p, List<PathLine> paths, double r,
    {double? nearM}) {
  final flat = _Flat(p.lat, p.lon);
  final limit = nearM ?? r;
  final out = <double>[];
  for (final l in paths) {
    var run = <double>[];
    var closest = double.infinity;
    void leave() {
      if (closest <= limit) out.addAll(run);
      run = [];
      closest = double.infinity;
    }

    for (var i = 1; i < l.points.length; i++) {
      final (ax, ay) = flat.xy(l.points[i - 1].$1, l.points[i - 1].$2);
      final (bx, by) = flat.xy(l.points[i].$1, l.points[i].$2);
      final dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy;
      if (len2 == 0) continue;
      final half = ax * dx + ay * dy;
      final t = (-half / len2).clamp(0.0, 1.0);
      final d = math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2));
      if (d >= r) {
        leave();
        continue;
      }
      closest = math.min(closest, d);
      final root = math.sqrt(
          math.max(0, half * half - len2 * (ax * ax + ay * ay - r * r)));
      for (final sign in const [-1, 1]) {
        final at = (-half + sign * root) / len2;
        if (at < 0 || at > 1) continue;
        run.add(
            (math.atan2(ax + at * dx, ay + at * dy) * 180 / math.pi + 360) %
                360);
        if (sign == 1) leave();
      }
    }
    leave();
  }
  final apart = <double>[];
  for (final b in out) {
    if (apart.every((x) => relativeAngle(x, b).abs() > 25)) apart.add(b);
  }
  return apart;
}

/// A way as evenly spaced points, to look up places and directions quickly.
class _Line {
  _Line(List<TrackPoint> way) : _guide = TrailGuide(way) {
    lengthM = _guide.lengthM;
    var i = 1;
    var done = 0.0;
    var seg = distanceBetween(way[0], way[1]);
    for (var s = 0.0; s <= lengthM; s += _stepM) {
      while (i < way.length - 1 && done + seg < s) {
        done += seg;
        i++;
        seg = distanceBetween(way[i - 1], way[i]);
      }
      final t = seg == 0 ? 0.0 : ((s - done) / seg).clamp(0.0, 1.0);
      final a = way[i - 1], b = way[i];
      _points.add(TrackPoint(
        lat: a.lat + (b.lat - a.lat) * t,
        lon: a.lon + (b.lon - a.lon) * t,
        accuracyM: 0,
        time: a.time,
      ));
    }
  }

  static const _stepM = 2.0;
  final TrailGuide _guide;
  late final double lengthM;
  final _points = <TrackPoint>[];

  TrackPoint at(double s) =>
      _points[(s / _stepM).round().clamp(0, _points.length - 1)];
  double bearing(double from, double to) => bearingDeg(at(from), at(to));

  /// In or beside a part that was not recorded: its straight line is a guess.
  bool guessed(double s) =>
      _guide.gaps.any((g) => s > g.fromM - 15 && s < g.toM + 15);

  bool street(double s) => _guide.streetAt(s);

  /// Every time the way passes within [withinM] of [p].
  List<double> passes(TrackPoint p, double withinM) {
    final out = <double>[];
    var best = withinM;
    double? bestAt;
    for (var i = 0; i < _points.length; i++) {
      final d = distanceBetween(_points[i], p);
      if (d <= best) {
        best = d;
        bestAt = i * _stepM;
      } else if (d > withinM && bestAt != null) {
        out.add(bestAt);
        bestAt = null;
        best = withinM;
      }
    }
    if (bestAt != null) out.add(bestAt);
    return out;
  }
}

/// Metres east and north of a point.
class _Flat {
  _Flat(this.lat, this.lon) : _cos = math.cos(lat * math.pi / 180);
  static const _m = 111195.0;
  final double lat, lon, _cos;
  (double, double) xy(double la, double lo) =>
      ((lo - lon) * _m * _cos, (la - lat) * _m);
  TrackPoint point(double x, double y) => TrackPoint(
        lat: lat + y / _m,
        lon: lon + x / (_m * _cos),
        accuracyM: 0,
        time: DateTime.utc(2000),
      );
}
