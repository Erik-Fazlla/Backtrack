import 'dart:convert';
import 'dart:io';

import 'package:backtrack/services/hill_lines.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_tile/vector_tile.dart';
import 'dart:typed_data';

/// With the real height file (maps/, not in git); skipped where missing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const file = 'maps/greece-terrain.pmtiles';
  final skip = !File(file).existsSync();

  testWidgets('a screen of Parnitha, at each closeness', (t) async {
    await t.runAsync(() async {
      for (final (zoom, half) in [(13, 0.03), (12, 0.06), (11, 0.12)]) {
        final hills = await HillLines.open(file);
        final tiles = HillLines.cover(
            38.17 - half, 23.72 - half / 2, 38.17 + half, 23.72 + half / 2, zoom);
        final w = Stopwatch()..start();
        final text = jsonEncode(await hills.geoJson(tiles));
        final first = w.elapsedMilliseconds;
        w.reset();
        await hills.geoJson(tiles);
        // ignore: avoid_print
        print('z$zoom: ${tiles.length} tiles, $first ms, again '
            '${w.elapsedMilliseconds} ms, ${text.length ~/ 1024} KB');
        final fs = (jsonDecode(text) as Map)['features'] as List;
        expect(fs, hasLength(2));
        for (final f in fs) {
          for (final l in f['geometry']['coordinates'] as List) {
            expect((l as List).length, greaterThan(1));
          }
        }
        final v = VectorTile.fromBytes(
            bytes: Uint8List.fromList(await hills.vectorTile(tiles.first)));
        expect(v.layers.single.name, 'lines');
        expect(v.layers.single.features, isNotEmpty);
        if (Platform.environment['OUT'] case final out?) {
          File('$out/hills$zoom.json').writeAsStringSync(text);
        }
        await hills.close();
      }
    });
  }, skip: skip);
}
