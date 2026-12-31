import 'dart:math' as math;

import 'geo.dart';
import 'route.dart';

/// The GPS strays 9 to 11 m between houses (walk of 2026-12-31): a way this
/// close to one already drawn is the same way.
const sameWayM = 15.0;

/// One line to draw. [at] holds, for every point, which recorded point it
/// comes with; the joints to the line it leaves or meets are not recorded.
class DrawnLine {
  const DrawnLine(this.points, this.at, {required this.back});
  final List<TrackPoint> points;
  final List<int> at;

  /// First walked on the way back.
  final bool back;
}

/// Walked this far, being close to the line means having come back to it...
const _backM = 40.0;

/// ...and this far is enough when walking the opposite way.
const _turnedM = 12.0;

/// A shorter change of colour is a button pressed a little early or late.
const _patchM = 40.0;
const _stepM = 5.0;

/// Leaving the old line for less than this much more is a GPS wobble.
const _wobbleM = 5.0;

/// The lines to draw for a journey: a way walked twice is drawn once. What was
/// not recorded is left out (see [gapLines]). For the eye only: guiding and
/// distances use the recorded points.
List<DrawnLine> drawnOnce(
  List<TrackPoint> points,
  List<RouteLeg> legs, {
  double within = sameWayM,
}) {
  final key = Object.hash(
    Object.hashAll(points.map(identityHashCode)),
    Object.hashAll(legs),
    within,
  );
  final known = _known.remove(key);
  final lines = known ?? _draw(points, legs, within);
  _known[key] = lines;
  if (_known.length > 6) _known.remove(_known.keys.first);
  return lines;
}

/// The same journey is asked for by the map and by its key, again and again.
final _known = <int, List<DrawnLine>>{};

class _Sample {
  _Sample(
    this.x,
    this.y,
    this.dx,
    this.dy,
    this.arc,
    this.at,
    this.recorded,
    this.back,
  );
  final double x, y;

  /// Which way it was walked, length 1 (or 0 when not known).
  final double dx, dy;

  /// Metres walked; a gap counts as very long.
  final double arc;

  /// Belongs to the way from point [at] - 1 to point [at].
  final int at;
  final bool recorded;
  bool back;

  bool shown = true;

  /// The nearest older line, and how far it is.
  int old = -1;
  double off = double.infinity;
}

List<DrawnLine> _draw(
  List<TrackPoint> pts,
  List<RouteLeg> legs,
  double within,
) {
  if (pts.length < 2) return const [];
  const perDegree = 111195.0;
  final lat0 = pts.first.lat, lon0 = pts.first.lon;
  final perLon = perDegree * math.cos(lat0 * math.pi / 180);

  final all = <_Sample>[];
  final starts = <int>{0};
  var leg = 0;
  for (var i = 0; i < pts.length; i++) {
    while (leg + 1 < legs.length && legs[leg + 1].start <= i) {
      leg++;
    }
    final back = legs[leg].back;
    final x = (pts[i].lon - lon0) * perLon, y = (pts[i].lat - lat0) * perDegree;
    if (i == 0) {
      all.add(_Sample(x, y, 0, 0, 0, i, true, back));
      continue;
    }
    final a = all.last;
    if (pts[i].gap) {
      starts.add(all.length);
      all.add(_Sample(x, y, 0, 0, a.arc + 1e6, i, true, back));
      continue;
    }
    final d = _dist(a.x, a.y, x, y);
    final n = math.max(1, (d / _stepM).ceil());
    for (var k = 1; k <= n; k++) {
      final t = k / n;
      all.add(
        _Sample(
          a.x + (x - a.x) * t,
          a.y + (y - a.y) * t,
          d == 0 ? 0 : (x - a.x) / d,
          d == 0 ? 0 : (y - a.y) / d,
          a.arc + d * t,
          i,
          k == n,
          back,
        ),
      );
    }
  }

  // Walk it once more, leaving a trace of what is drawn.
  final cell = within + _wobbleM;
  final trace = <(int, int), List<int>>{};
  (int, int) cellOf(_Sample s) => ((s.x / cell).floor(), (s.y / cell).floor());
  for (var k = 0; k < all.length; k++) {
    final s = all[k];
    final (cx, cy) = cellOf(s);
    for (var ix = cx - 1; ix <= cx + 1; ix++) {
      for (var iy = cy - 1; iy <= cy + 1; iy++) {
        for (final o in trace[(ix, iy)] ?? const <int>[]) {
          final p = all[o];
          final since = s.arc - p.arc;
          if (!p.shown || since < _turnedM) continue;
          if (since < _backM && s.dx * p.dx + s.dy * p.dy > -0.5) continue;
          final d = _dist(s.x, s.y, p.x, p.y);
          if (d < s.off && d <= cell) {
            s.off = d;
            s.old = o;
          }
        }
      }
    }
    if (s.off <= within) {
      s.shown = false;
      // Just turned round: the way from the turn to here is retraced too.
      if (k > 0 && all[k - 1].shown && s.arc - all[s.old].arc < _backM * 1.5) {
        final turn = (s.arc + all[s.old].arc) / 2;
        for (var j = k - 1; j > 0 && all[j].arc > turn; j--) {
          all[j].shown = false;
          all[j].old = -1;
        }
      }
    } else {
      (trace[cellOf(s)] ??= []).add(k);
    }
  }

  List<(int, int)> runs() {
    final out = <(int, int)>[];
    for (var k = 0; k < all.length; k++) {
      if (k == 0 || starts.contains(k) || all[k].shown != all[k - 1].shown) {
        out.add((k, k));
      } else {
        out.last = (out.last.$1, k);
      }
    }
    return out;
  }

  bool between(int a, int b) =>
      a > 0 &&
      b + 1 < all.length &&
      !starts.contains(a) &&
      !starts.contains(b + 1);
  for (final (a, b) in runs()) {
    if (!between(a, b)) continue;
    if (all[a].shown) {
      if ([for (var k = a; k <= b; k++) all[k].off].reduce(math.max) <= cell) {
        for (var k = a; k <= b; k++) {
          all[k].shown = false;
        }
      }
    } else if (all[a].old >= 0) {
      // Straight across an older line, not along it.
      final walked = all[b].arc - all[a].arc;
      final along = (all[all[b].old].arc - all[all[a].old].arc).abs();
      if (walked < 4 * within && along < walked / 2) {
        for (var k = a; k <= b; k++) {
          all[k].shown = true;
        }
      }
    }
  }

  TrackPoint pointAt(double x, double y, int at) => TrackPoint(
    lat: lat0 + y / perDegree,
    lon: lon0 + x / perLon,
    accuracyM: pts[at].accuracyM,
    time: pts[at].time,
  );

  // Where a new way leaves or meets the old line: where they are closest,
  // not where they are already far apart.
  int joint(int k, int step) {
    var best = k;
    var bestScore = double.infinity;
    for (var j = k; j >= 0 && j < all.length; j += step) {
      final s = all[j];
      final gone = (s.arc - all[k].arc).abs();
      if (j != k && (s.shown || s.old < 0) || gone > 60) break;
      final score = s.off + gone * 0.4;
      if (s.old >= 0 && score < bestScore) {
        best = j;
        bestScore = score;
      }
    }
    return best;
  }

  for (final (a, b) in runs()) {
    if (all[a].shown) _dropPatches(all, a, b);
  }

  final lines = <DrawnLine>[];
  for (final (a, b) in runs()) {
    if (!all[a].shown) continue;
    var from = a, to = b;
    if (a > 0 && !starts.contains(a)) from = joint(a - 1, -1);
    if (b + 1 < all.length && !starts.contains(b + 1) && all[b + 1].old >= 0) {
      to = joint(b + 1, 1);
    }
    var line = <TrackPoint>[];
    var at = <int>[];
    var back = all[a].back;
    void add(TrackPoint p, int i) {
      line.add(p);
      at.add(i);
    }

    void meet(int k) {
      final o = all[k].old;
      if (o >= 0) add(pointAt(all[o].x, all[o].y, all[k].at), all[k].at);
    }

    if (from < a) meet(from);
    for (var k = from; k <= to; k++) {
      final s = all[k];
      // The first point of a way back is where it was turned round.
      if (k > from && s.back != back && k <= b) {
        if (line.length > 1) lines.add(DrawnLine(line, at, back: back));
        line = [line.last];
        at = [at.last];
        back = s.back;
      }
      if (s.recorded) {
        add(pts[s.at], s.at);
      } else if (k == from || k == to) {
        add(pointAt(s.x, s.y, s.at), s.at);
      }
    }
    if (to > b) meet(to);
    if (line.length > 1) lines.add(DrawnLine(line, at, back: back));
  }
  return lines;
}

/// Give short patches of the other colour the colour of what comes next, or
/// before at the end.
void _dropPatches(List<_Sample> all, int a, int b) {
  final parts = <(int, int)>[];
  for (var k = a; k <= b; k++) {
    if (k == a || all[k].back != all[k - 1].back) {
      parts.add((k, k));
    } else {
      parts.last = (parts.last.$1, k);
    }
  }
  for (var i = parts.length - 1; i >= 0 && parts.length > 1; i--) {
    final (from, to) = parts[i];
    if (all[to].arc - all[from].arc >= _patchM) continue;
    final back = i + 1 < parts.length
        ? all[parts[i + 1].$1].back
        : all[parts[i - 1].$1].back;
    for (var k = from; k <= to; k++) {
      all[k].back = back;
    }
  }
}

double _dist(double ax, double ay, double bx, double by) =>
    math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by));
