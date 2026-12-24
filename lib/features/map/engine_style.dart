import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// Style for the native map engine (MapLibre): the offline [mapPath] file
/// when there is one, else OpenStreetMap's online tiles.
Future<String> engineStyle({
  required String? mapPath,
  required bool dark,
  Future<String> Function(String asset)? load,
}) async {
  if (mapPath == null) {
    return jsonEncode({
      'version': 8,
      'sources': {
        'osm': {
          'type': 'raster',
          'tiles': ['https://tile.openstreetmap.org/{z}/{x}/{y}.png'],
          'tileSize': 256,
          'maxzoom': 19,
          'attribution': '© OpenStreetMap contributors',
        },
      },
      'layers': [
        {'id': 'osm', 'type': 'raster', 'source': 'osm'},
      ],
    });
  }
  final layers = await (load ?? rootBundle.loadString)(
      'assets/map/${dark ? 'dark' : 'light'}.json');
  return jsonEncode({
    'version': 8,
    'glyphs': 'asset://flutter_assets/assets/map/fonts/{fontstack}/{range}.pbf',
    'sources': {
      'protomaps': {
        'type': 'vector',
        'url': 'pmtiles://file://${Uri.encodeFull(mapPath)}',
        'attribution': '© OpenStreetMap contributors, Protomaps',
      },
    },
    'layers': jsonDecode(layers),
  });
}
