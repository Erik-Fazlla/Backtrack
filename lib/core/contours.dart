import 'dart:math' as math;
import 'dart:typed_data';

/// One height line: points as x, y, x, y… in grid steps.
class Contour {
  Contour(this.height, this.xy);
  final int height;
  final Float32List xy;
}

/// Lines of equal height over a square grid of [side] x [side] samples, one
/// every [step] metres. Samples without a height are NaN: no line there.
List<Contour> contours(Float32List h, int side, int step) {
  // Cell edges crossed by each height, as pairs that belong together.
  final pieces = <int, List<int>>{};
  // Edge ids: 2 * sample for the edge to its right, +1 for the one below.
  for (var y = 0; y < side - 1; y++) {
    for (var x = 0; x < side - 1; x++) {
      final i = y * side + x;
      final a = h[i], b = h[i + 1], c = h[i + side + 1], d = h[i + side];
      final low = math.min(math.min(a, b), math.min(c, d));
      final high = math.max(math.max(a, b), math.max(c, d));
      if (low.isNaN || high.isNaN) continue;
      final top = 2 * i, left = top + 1;
      final right = 2 * (i + 1) + 1, bottom = 2 * (i + side);
      for (var z = (low / step).floor() * step + step; z <= high; z += step) {
        final kind = (a >= z ? 8 : 0) |
            (b >= z ? 4 : 0) |
            (c >= z ? 2 : 0) |
            (d >= z ? 1 : 0);
        final out = pieces[z] ??= [];
        switch (kind) {
          case 1 || 14:
            out..add(left)..add(bottom);
          case 2 || 13:
            out..add(bottom)..add(right);
          case 3 || 12:
            out..add(left)..add(right);
          case 4 || 11:
            out..add(top)..add(right);
          case 6 || 9:
            out..add(top)..add(bottom);
          case 7 || 8:
            out..add(left)..add(top);
          case 5 || 10:
            // A saddle: the middle says which corners are joined.
            final joined = ((a + b + c + d) / 4 >= z) == (kind == 10);
            out
              ..add(left)..add(joined ? bottom : top)
              ..add(joined ? top : bottom)..add(right);
        }
      }
    }
  }
  return [
    for (final MapEntry(key: z, value: ends) in pieces.entries)
      ..._joined(h, side, z, ends),
  ];
}

/// The pieces of one height, put together into long lines.
Iterable<Contour> _joined(
    Float32List h, int side, int z, List<int> ends) sync* {
  // Every edge is shared by at most two pieces.
  final at = <int, int>{}, also = <int, int>{};
  for (var i = 0; i < ends.length; i++) {
    at.containsKey(ends[i]) ? also[ends[i]] = i : at[ends[i]] = i;
  }
  final used = Uint8List(ends.length >> 1);
  int? next(int end) {
    final a = at[ends[end]], b = also[ends[end]];
    final other = a == end ? b : a;
    return other == null || used[other >> 1] == 1 ? null : other;
  }

  List<int> walk(int from) {
    final line = <int>[];
    int? end = from;
    while (end != null) {
      used[end >> 1] = 1;
      final far = end ^ 1;
      line.add(ends[far]);
      end = next(far);
    }
    return line;
  }

  for (var p = 0; p < used.length; p++) {
    if (used[p] == 1) continue;
    final ahead = walk(2 * p); // from this piece's first end onwards
    final back = next(2 * p);
    final edges = [
      if (back != null) ...walk(back).reversed,
      ends[2 * p],
      ...ahead,
    ];
    final closed = edges.first == edges.last;
    // A tiny ring is a bump in the data, not a hill.
    if (closed && edges.length < 9) continue;
    yield Contour(z, _points(h, side, z, edges));
  }
}

Float32List _points(Float32List h, int side, int z, List<int> edges) {
  final out = Float32List(edges.length * 2);
  var n = 0;
  for (var i = 0; i < edges.length; i++) {
    final s = edges[i] >> 1, down = edges[i].isOdd;
    final from = h[s], to = h[down ? s + side : s + 1];
    final t = (z - from) / (to - from);
    final x = s % side + (down ? 0.0 : t), y = s ~/ side + (down ? t : 0.0);
    // Leave out a point that lies on the line between its neighbours.
    if (n >= 4) {
      final ax = out[n - 4], ay = out[n - 3], bx = out[n - 2], by = out[n - 1];
      final dx = x - ax, dy = y - ay;
      final off = ((bx - ax) * dy - (by - ay) * dx).abs();
      if (off < 0.08 * math.sqrt(dx * dx + dy * dy)) n -= 2;
    }
    out[n++] = x;
    out[n++] = y;
  }
  return Float32List.sublistView(out, 0, n);
}

/// Evens out the steps of the height data, so the lines run smoothly.
Float32List smoothed(Float32List h, int side) {
  final a = Float32List(h.length), b = Float32List(h.length);
  for (final (from, to, step) in [(h, a, 1), (a, b, side)]) {
    for (var i = 0; i < h.length; i++) {
      final edge = step == 1
          ? i % side == 0 || i % side == side - 1
          : i < side || i >= h.length - side;
      to[i] = edge
          ? from[i]
          : (from[i - step] + 2 * from[i] + from[i + step]) / 4;
    }
  }
  return b;
}
