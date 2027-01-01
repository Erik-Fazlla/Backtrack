import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/contours.dart';
import 'terrain.dart';

typedef HillTile = ({int z, int x, int y});

/// Height lines (contours) from an offline height file, made tile by tile.
/// The closer you look, the more lines: every 100, 50 or 20 m.
class HillLines {
  HillLines(this._terrain);
  final Terrain _terrain;

  static Future<HillLines> open(String path) async =>
      HillLines(await Terrain.open(path));

  Future<void> close() => _terrain.close();

  static const minZoom = 11, maxZoom = 13;

  /// Metres between two lines, and which ones are drawn thick.
  static (int, int) stepAt(int zoom) => switch (zoom) {
        <= 11 => (100, 500),
        12 => (50, 250),
        _ => (20, 100),
      };

  final _done = <HillTile, Future<List<Contour>>>{};
  int _sinceForget = 0;

  /// The lines of one tile, in 0..1 across it.
  Future<List<Contour>> tile(HillTile t) {
    final known = _done.remove(t);
    if (known != null) return _done[t] = known; // used last, kept longest
    if (_done.length >= 60) _done.remove(_done.keys.first);
    return _done[t] = _make(t);
  }

  Future<List<Contour>> _make(HillTile t) async {
    // Samples to a tile, and how many of the file's samples apart.
    final fine = 512 >> (t.z - _terrain.zoom);
    final apart = math.max(1, fine ~/ 256), n = fine ~/ apart;
    // One more on each side for the smoothing, one for the next tile's edge.
    final side = n + 4;
    final h = await _terrain.grid(
        t.x * fine - 2 * apart, t.y * fine - 2 * apart, side, apart);
    if (++_sinceForget > 24) {
      _sinceForget = 0;
      _terrain.forget();
    }
    final step = stepAt(t.z).$1;
    return Isolate.run(() {
      final lines = contours(smoothed(h, side), side, step);
      for (final l in lines) {
        for (var i = 0; i < l.xy.length; i++) {
          l.xy[i] = (l.xy[i] - 2 + 0.5 / apart) / n;
        }
      }
      return lines;
    });
  }

  /// The tiles that cover an area, at most [most]; coarser if need be.
  static List<HillTile> cover(
      double south, double west, double north, double east, int zoom,
      {int most = 24}) {
    for (var z = zoom.clamp(minZoom, maxZoom); z >= minZoom; z--) {
      final (x0, y0) = _at(north, west, z);
      final (x1, y1) = _at(south, east, z);
      if ((x1 - x0 + 1) * (y1 - y0 + 1) > most) continue;
      return [
        for (var y = y0; y <= y1; y++)
          for (var x = x0; x <= x1; x++) (z: z, x: x, y: y),
      ];
    }
    return const [];
  }

  static (int, int) _at(double lat, double lon, int z) {
    final n = 1 << z, r = lat * math.pi / 180;
    final y = (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * n;
    return (((lon + 180) / 360 * n).floor(), y.floor());
  }

  /// A point of a tile as longitude, latitude.
  static (double, double) place(HillTile t, double x, double y) {
    final n = 1 << t.z;
    final m = math.pi * (1 - 2 * (t.y + y) / n);
    return (
      (t.x + x) / n * 360 - 180,
      math.atan((math.exp(m) - math.exp(-m)) / 2) * 180 / math.pi,
    );
  }

  /// The lines of these tiles for the flat map (GeoJSON).
  Future<Map<String, dynamic>> geoJson(List<HillTile> tiles) async {
    final lines = [for (final t in tiles) (t, await tile(t))];
    return Isolate.run(() {
      final parts = {true: <Object>[], false: <Object>[]};
      for (final (t, cs) in lines) {
        final thick = stepAt(t.z).$2;
        for (final c in cs) {
          parts[c.height % thick == 0]!.add([
            for (var i = 0; i < c.xy.length; i += 2) _pair(t, c.xy, i),
          ]);
        }
      }
      return {
        'type': 'FeatureCollection',
        'features': [
          for (final MapEntry(key: thick, value: ls) in parts.entries)
            {
              'type': 'Feature',
              'properties': {'big': thick},
              'geometry': {'type': 'MultiLineString', 'coordinates': ls},
            },
        ],
      };
    });
  }

  /// About a metre exact: shorter to send to the map.
  static List<double> _pair(HillTile t, Float32List xy, int i) {
    final (lon, lat) = place(t, xy[i], xy[i + 1]);
    return [(lon * 1e5).round() / 1e5, (lat * 1e5).round() / 1e5];
  }

  /// The lines of one tile for the 3D view (a Mapbox vector tile with one
  /// layer, `lines`, and the property `big`).
  Future<List<int>> vectorTile(HillTile t) async {
    final cs = await tile(t);
    if (cs.isEmpty) return const [];
    return Isolate.run(() {
      final thick = stepAt(t.z).$2;
      final layer = BytesBuilder();
      _field(layer, 1, utf8.encode('lines'));
      for (final big in [true, false]) {
        final shape = BytesBuilder();
        var px = 0, py = 0;
        for (final c in cs) {
          if ((c.height % thick == 0) != big) continue;
          for (var i = 0; i < c.xy.length; i += 2) {
            final x = (c.xy[i] * 4096).round(), y = (c.xy[i + 1] * 4096).round();
            if (i == 0) _number(shape, 1 << 3 | 1);
            if (i == 2) _number(shape, (c.xy.length ~/ 2 - 1) << 3 | 2);
            _number(shape, _signed(x - px));
            _number(shape, _signed(y - py));
            (px, py) = (x, y);
          }
        }
        if (shape.isEmpty) continue;
        final feature = BytesBuilder();
        _field(feature, 2, [0, big ? 1 : 0]);
        _number(feature, 3 << 3);
        _number(feature, 2); // a line
        _field(feature, 4, shape.takeBytes());
        _field(layer, 2, feature.takeBytes());
      }
      _field(layer, 3, utf8.encode('big'));
      _field(layer, 4, [7 << 3, 0]);
      _field(layer, 4, [7 << 3, 1]);
      _number(layer, 15 << 3);
      _number(layer, 2);
      final out = BytesBuilder();
      _field(out, 3, layer.takeBytes());
      return out.takeBytes();
    });
  }

  static int _signed(int v) => v >= 0 ? v * 2 : -v * 2 - 1;

  static void _number(BytesBuilder to, int v) {
    while (v > 127) {
      to.addByte(v & 127 | 128);
      v >>= 7;
    }
    to.addByte(v);
  }

  static void _field(BytesBuilder to, int id, List<int> bytes) {
    _number(to, id << 3 | 2);
    _number(to, bytes.length);
    to.add(bytes);
  }
}
