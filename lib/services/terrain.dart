import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pmtiles/pmtiles.dart';

import '../core/geo.dart';

/// Ground heights from an offline height file (Mapterhorn, Terrarium-coded
/// WebP tiles, about 30 m detail).
class Terrain {
  Terrain._(this._archive);
  final PmTilesArchive _archive;
  final _tiles = <(int, int), Future<_Tile?>>{};

  static Future<Terrain> open(String path) async =>
      Terrain._(await PmTilesArchive.from(path));

  Future<void> close() => _archive.close();

  /// Ground height under each point; null where the file has no data.
  Future<List<double?>> heights(List<TrackPoint> pts) async =>
      [for (final p in pts) await heightAt(p.lat, p.lon)];

  Future<double?> heightAt(double lat, double lon) async {
    final n = 1 << _archive.maxZoom;
    final r = lat * math.pi / 180;
    final tx = (lon + 180) / 360 * n;
    final ty =
        (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * n;
    final size = (await _tile(tx.floor(), ty.floor()))?.size;
    if (size == null) return null;
    // Blend the four height samples around the point.
    final x = tx * size - 0.5, y = ty * size - 0.5;
    final x0 = x.floor(), y0 = y.floor();
    final fx = x - x0, fy = y - y0;
    Future<double?> at(int px, int py) async =>
        (await _tile(px ~/ size, py ~/ size))?.at(px % size, py % size);
    final a = await at(x0, y0), b = await at(x0 + 1, y0);
    final c = await at(x0, y0 + 1), d = await at(x0 + 1, y0 + 1);
    if (a == null || b == null || c == null || d == null) return null;
    return (a * (1 - fx) + b * fx) * (1 - fy) +
        (c * (1 - fx) + d * fx) * fy;
  }

  /// Zoom of the height data.
  int get zoom => _archive.maxZoom;

  /// [side] x [side] heights from sample ([x], [y]) of the whole world's grid
  /// (512 samples to a tile), one every [step]. NaN where there is no data.
  Future<Float32List> grid(int x, int y, int side, int step) async {
    const size = 512;
    final out = Float32List(side * side)..fillRange(0, side * side, double.nan);
    final last = (side - 1) * step;
    for (var ty = y ~/ size; ty <= (y + last) ~/ size; ty++) {
      for (var tx = x ~/ size; tx <= (x + last) ~/ size; tx++) {
        final tile = await _tile(tx, ty);
        if (tile == null || tile.size != size) continue;
        for (var j = 0; j < side; j++) {
          final py = y + j * step - ty * size;
          if (py < 0 || py >= size) continue;
          for (var i = 0; i < side; i++) {
            final px = x + i * step - tx * size;
            if (px >= 0 && px < size) out[j * side + i] = tile.at(px, py);
          }
        }
      }
    }
    return out;
  }

  /// Lets go of the height pictures read so far (1 MB each).
  void forget() => _tiles.clear();

  Future<_Tile?> _tile(int x, int y) => _tiles[(x, y)] ??= _load(x, y);

  Future<_Tile?> _load(int x, int y) async {
    try {
      final t = await _archive.tile(ZXY(_archive.maxZoom, x, y).toTileId());
      final codec =
          await ui.instantiateImageCodec(Uint8List.fromList(t.bytes()));
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final size = image.width;
      image.dispose();
      codec.dispose();
      return data == null ? null : _Tile(size, data);
    } catch (_) {
      return null; // outside the file
    }
  }
}

class _Tile {
  _Tile(this.size, this._rgba);
  final int size;
  final ByteData _rgba;

  double at(int x, int y) {
    final i = (y * size + x) * 4;
    return _rgba.getUint8(i) * 256.0 +
        _rgba.getUint8(i + 1) +
        _rgba.getUint8(i + 2) / 256 -
        32768;
  }
}
