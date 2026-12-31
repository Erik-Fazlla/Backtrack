import 'geo.dart';
import 'trail_guide.dart';

/// One part of a journey: everything from point [start] up to the next part,
/// walked away from home or on the way back.
class RouteLeg {
  const RouteLeg(this.start, {required this.back});

  /// A journey with one part: only going.
  static const single = [RouteLeg(0, back: false)];

  /// Index of its first point.
  final int start;
  final bool back;

  @override
  bool operator ==(Object other) =>
      other is RouteLeg && other.start == start && other.back == back;
  @override
  int get hashCode => Object.hash(start, back);
  @override
  String toString() => '${back ? 'back' : 'out'}@$start';
}

/// The parts after turning round (or off) with [count] points walked. A part
/// without points was a mistaken tap: it disappears.
List<RouteLeg> turn(List<RouteLeg> legs,
    {required bool back, required int count}) {
  final out = [...legs];
  while (out.length > 1 && out.last.start >= count) {
    out.removeLast();
  }
  if (out.last.back != back) out.add(RouteLeg(count, back: back));
  return List.unmodifiable(out);
}

bool hasWayBack(List<RouteLeg> legs) => legs.any((l) => l.back);

/// Recording went on this far from where it had ended: the way in between is
/// unknown. Less is within what the GPS strays.
const gapM = 20.0;

/// [points] cut where the way was not recorded.
List<List<TrackPoint>> splitAtGaps(List<TrackPoint> points) {
  final cuts = [
    0,
    for (var i = 1; i < points.length; i++)
      if (points[i].gap) i,
    points.length,
  ];
  return [
    for (var i = 1; i < cuts.length; i++)
      points.sublist(cuts[i - 1], cuts[i]),
  ];
}

/// Both ends of every part that was not recorded.
List<List<TrackPoint>> gapLines(List<TrackPoint> points) => [
      for (var i = 1; i < points.length; i++)
        if (points[i].gap) [points[i - 1], points[i]],
    ];

/// The lines to draw for the going ([back] false) or returning parts. Each
/// begins at the last point of the part before it, so they join up; parts
/// that were not recorded are left out (see [gapLines]).
List<List<TrackPoint>> legLines(List<TrackPoint> points, List<RouteLeg> legs,
        {required bool back}) =>
    [
      for (final (i, l) in legs.indexed)
        if (l.back == back)
          for (final s in splitAtGaps(_slice(points, legs, i)))
            if (s.length > 1) s,
    ];

List<TrackPoint> _slice(List<TrackPoint> points, List<RouteLeg> legs, int i) {
  final to = i + 1 < legs.length ? legs[i + 1].start : points.length;
  final from = legs[i].start == 0 ? 0 : legs[i].start - 1;
  final n = points.length;
  return from >= n ? const [] : points.sublist(from, to > n ? n : to);
}

/// Metres walked going or returning.
double legDistance(List<TrackPoint> points, List<RouteLeg> legs,
    {required bool back}) {
  var d = 0.0;
  for (final l in legLines(points, legs, back: back)) {
    d += trailDistance(l);
  }
  return d;
}

/// The way home, from the start to where the last going part ended: one line,
/// without the detours you already came back from. Walk it in reverse.
class WayHome {
  const WayHome(this.line, this.alongM);

  final List<TrackPoint> line;

  /// How far along [line] you are now.
  final double alongM;
}

/// On the trail for the purpose of joining it: the way home may jump this far
/// between two parts.
const _joinM = 20.0;

WayHome wayHome(List<TrackPoint> points, List<RouteLeg> legs) {
  var home = <TrackPoint>[];
  // Where you turned off, and the steps since you left the trail.
  var cutM = 0.0;
  var since = <TrackPoint>[];

  // After a gap you may be anywhere, also back on the trail: judge that part
  // like a new one.
  final parts = [
    for (final (i, leg) in legs.indexed)
      for (final walked in splitAtGaps(points.sublist(leg.start,
          i + 1 < legs.length ? legs[i + 1].start : points.length)))
        (leg.back, walked),
  ];
  TrailGuide? guide;
  TrailPosition? pos;
  for (final (back, walked) in parts) {
    if (!back) {
      guide = null;
      if (home.isEmpty) {
        home = walked;
      } else if (walked.isNotEmpty) {
        home = _goOn([..._upTo(home, cutM), ...since], walked);
      } else {
        continue; // turned off, not a step taken yet
      }
      cutM = double.infinity;
      since = [];
      continue;
    }
    if (home.length < 2) continue;
    if (guide == null) {
      guide = TrailGuide(home);
      cutM = guide.lengthM;
      since = [];
      pos = guide.at(cutM);
    }
    for (final p in walked) {
      pos = guide.locate(p, near: pos);
      if (pos.offTrailM <= _joinM) {
        cutM = pos.alongM;
        since = [];
      } else {
        since.add(p);
      }
    }
  }
  if (home.length < 2) return WayHome(List.unmodifiable(home), 0);
  final length = TrailGuide(home).lengthM;
  return WayHome(List.unmodifiable(home), cutM < length ? cutM : length);
}

/// Off to a new destination from the end of [line]. People press the button
/// first and turn off later: as long as [walked] still follows the trail, that
/// stretch must not end up in the way home as a detour up and down again.
List<TrackPoint> _goOn(List<TrackPoint> line, List<TrackPoint> walked) {
  if (line.length < 2) return [...line, ...walked];
  final guide = TrailGuide(line);
  var pos = guide.at(guide.lengthM);
  var cutM = guide.lengthM;
  var from = 0;
  var best = 0.0, gone = 0.0, lastOn = 0.0;
  var prev = line.last;
  for (final (i, p) in walked.indexed) {
    gone += distanceBetween(prev, p);
    prev = p;
    pos = guide.locate(p, near: pos);
    if (pos.offTrailM > _joinM) {
      if (gone - lastOn > _leftM) break; // really left, not a GPS wobble
      continue;
    }
    lastOn = gone;
    // Where two paths part slowly, cut at the fork, not 20 m to the side:
    // further along is better, but not at the price of a wider jump.
    final score = pos.offTrailM - gone * 0.1;
    if (score <= best) {
      best = score;
      cutM = pos.alongM;
      from = i + 1;
    }
  }
  final rest = from < walked.length ? from : walked.length - 1;
  return [..._upTo(line, cutM), ...walked.skip(rest)];
}

/// Off the trail for this many metres of walking: you have left it.
const _leftM = 50.0;

/// [line] up to [alongM], ending exactly there.
List<TrackPoint> _upTo(List<TrackPoint> line, double alongM) {
  final guide = TrailGuide(line);
  if (alongM >= guide.lengthM) return line;
  final at = guide.pointAtAlong(alongM);
  final last = guide.segmentAt(alongM);
  return [
    ...line.take(last + 1),
    if (alongM > 0) line[last + 1].gap ? at.afterGap() : at,
  ];
}
