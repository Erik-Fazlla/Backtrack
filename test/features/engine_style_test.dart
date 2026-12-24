import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:backtrack/features/map/engine_style.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    test('offline style (dark: $dark) asks for nothing online', () async {
      final text = await engineStyle(
          mapPath: '/storage/my maps/greece.pmtiles',
          dark: dark,
          load: (a) => File(a).readAsString());
      expect(text, isNot(contains('http')));
      final s = jsonDecode(text) as Map;
      final source = (s['sources'] as Map)['protomaps'] as Map;
      expect(source['url'], 'pmtiles://file:///storage/my%20maps/greece.pmtiles');
      for (final l in s['layers'] as List) {
        final layout = (l as Map)['layout'] as Map? ?? {};
        expect(layout.containsKey('icon-image'), isFalse, reason: '${l['id']}');
        if (l['type'] == 'symbol') expect(layout['text-font'], ['Roboto']);
      }
    });
  }

  test('no offline map: OpenStreetMap with credit', () async {
    final text = await engineStyle(mapPath: null, dark: false);
    expect(text, contains('tile.openstreetmap.org'));
    expect(text, contains('OpenStreetMap contributors'));
  });

  test('zoomed out, one world is wider than any phone or tablet screen', () {
    // Diagonal of a big tablet, since the map can be turned.
    expect(512 * math.pow(2, minMapZoom), greaterThan(1700));
  });

  test('label fonts exist for every character range', () {
    for (var c = 0; c < 65536; c += 256) {
      expect(File('assets/map/fonts/Roboto/$c-${c + 255}.pbf').existsSync(),
          isTrue);
    }
  });
}
