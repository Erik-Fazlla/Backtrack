import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/drawn_once.dart';
import '../core/geo.dart';
import '../core/route.dart';
import 'hill_lines.dart';
import 'journey_repo.dart';
import 'offline_maps.dart';
import 'path_source.dart';

typedef MiniLine = List<(double, double)>;

/// A journey with the ground around it, in 0..1 across a square.
class MiniMap {
  const MiniMap(this.trail, this.streets, this.hills, this.bigHills);
  final List<MiniLine> trail, streets, hills, bigHills;
}

/// Makes the small maps in the Library from the offline files, one at a
/// time and only for journeys that come into view.
class MiniMaps {
  MiniMaps(this._repo, this._maps);
  final JourneyRepo _repo;
  final OfflineMaps? _maps;

  final _made = <int, (Object, Future<MiniMap>)>{};
  Future<void> _before = Future.value();

  Future<MiniMap> of(Journey j) {
    // A walk that grew, or a map file that was added: made again.
    final from = (
      j.endedAt, j.distanceM,
      _maps?.regionFor(j.minLat, j.minLon)?.path,
      _maps?.terrainFor(j.minLat, j.minLon)?.path,
    );
    final known = _made[j.id];
    if (known != null && known.$1 == from) return known.$2;
    final map = _before.then((_) => _make(j));
    _before = map.then((_) {}, onError: (_) {});
    _made[j.id] = (from, map);
    return map;
  }

  Future<MiniMap> _make(Journey j) async {
    final clock = Stopwatch()..start();
    final points = await _repo.points(j.id);
    final (w, n) = _world(j.maxLat, j.minLon);
    final (e, s) = _world(j.minLat, j.maxLon);
    // Some ground around the trail, and never less than about 400 m.
    final metre = 1 / (40075016 * math.cos(j.minLat * math.pi / 180));
    final size = math.max(math.max(e - w, s - n) * 1.25, 400 * metre);
    final west = (w + e - size) / 2, north = (n + s - size) / 2;
    (double, double) at(double lat, double lon) {
      final (x, y) = _world(lat, lon);
      return ((x - west) / size, (y - north) / size);
    }

    final step = math.max(1, points.length ~/ 400);
    final trail = <MiniLine>[
      for (final l in drawnOnce(points, RouteLeg.single))
        if (l.points.length > 1)
          [
            for (var i = 0; i < l.points.length; i += step)
              at(l.points[i].lat, l.points[i].lon),
            at(l.points.last.lat, l.points.last.lon),
          ],
    ];
    final (top, left) = _place(west, north);
    final (bottom, right) = _place(west + size, north + size);
    var streets = const <MiniLine>[];
    final hills = <MiniLine>[], bigHills = <MiniLine>[];
    try {
      final file = _maps?.regionFor(j.minLat, j.minLon)?.path;
      if (file != null) {
        streets = await _streets(file, top, left, bottom, right,
            west: west, north: north, size: size);
      }
      final ground = _maps?.terrainFor(j.minLat, j.minLon)?.path;
      if (ground != null) {
        final lines = await HillLines.open(ground);
        try {
          final zoom = (-math.log(size) / math.ln2).floor();
          for (final t in HillLines.cover(bottom, left, top, right, zoom)) {
            final tile = 1 / (1 << t.z);
            for (final c in await lines.tile(t)) {
              final big = c.height % HillLines.stepAt(t.z).$2 == 0;
              _inside([
                for (var i = 0; i < c.xy.length; i += 2)
                  (
                    ((t.x + c.xy[i]) * tile - west) / size,
                    ((t.y + c.xy[i + 1]) * tile - north) / size,
                  ),
              ], big ? bigHills : hills);
            }
          }
        } finally {
          await lines.close();
        }
      }
    } catch (e) {
      debugPrint('[mini] $e'); // the trail alone is still a picture
    }
    debugPrint('[mini] ${j.id}: ${clock.elapsedMilliseconds} ms, '
        '${streets.length} streets, ${hills.length + bigHills.length} hill lines');
    return MiniMap(trail, streets, hills, bigHills);
  }

  /// Reading map tiles is heavy, so it happens next to the app, not in it.
  static Future<List<MiniLine>> _streets(String file, double top, double left,
          double bottom, double right,
          {required double west, required double north, required double size}) =>
      Isolate.run(() async {
        final source = await PathSource.open(file);
        try {
          TrackPoint corner(double lat, double lon) => TrackPoint(
              lat: lat, lon: lon, accuracyM: 0, time: DateTime.utc(2000));
          final out = <MiniLine>[];
          for (final p in await source.around(
              [corner(top, left), corner(bottom, right)],
              marginM: 0, maxTiles: 4)) {
            _inside([
              for (final (lat, lon) in p.points)
                () {
                  final (x, y) = _world(lat, lon);
                  return ((x - west) / size, (y - north) / size);
                }(),
            ], out);
          }
          return out;
        } finally {
          await source.close();
        }
      });

  /// Keeps the parts of a line that can be seen.
  static void _inside(MiniLine line, List<MiniLine> out) {
    bool near((double, double) p) =>
        p.$1 > -0.1 && p.$1 < 1.1 && p.$2 > -0.1 && p.$2 < 1.1;
    var run = <(double, double)>[];
    for (var i = 0; i < line.length; i++) {
      final seen = near(line[i]) ||
          (i > 0 && near(line[i - 1])) ||
          (i + 1 < line.length && near(line[i + 1]));
      if (seen) run.add(line[i]);
      if (!seen || i == line.length - 1) {
        if (run.length > 1) out.add(run);
        run = [];
      }
    }
  }

  /// Where a place is on the whole world's square map, 0..1.
  static (double, double) _world(double lat, double lon) {
    final r = lat * math.pi / 180;
    return (
      (lon + 180) / 360,
      (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2,
    );
  }

  static (double, double) _place(double x, double y) {
    final m = math.pi * (1 - 2 * y);
    return (
      math.atan((math.exp(m) - math.exp(-m)) / 2) * 180 / math.pi,
      x * 360 - 180,
    );
  }
}
