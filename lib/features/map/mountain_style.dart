import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'engine_style.dart';

/// Source and layers of the height lines.
const hillLinesSource = 'hill-lines';

/// The offline map as a hiking map: woods, water and paths stand out, and
/// where there is a height file also shaded slopes and height lines.
Future<String> mountainStyle({
  required String? mapPath,
  required String? terrainPath,
  required bool dark,
  bool calm = false,
  Future<String> Function(String asset)? load,
}) async {
  final style = jsonDecode(
          await engineStyle(mapPath: mapPath, dark: dark, load: load))
      as Map<String, dynamic>;
  if (mapPath == null) return jsonEncode(style);
  final sources = style['sources'] as Map<String, dynamic>;
  if (terrainPath != null) {
    sources['hills'] = {
      'type': 'raster-dem',
      'url': 'pmtiles://file://${Uri.encodeFull(terrainPath)}',
      'encoding': 'terrarium',
      'tileSize': 512,
      'attribution': '© Mapterhorn',
    };
    sources[hillLinesSource] = {
      'type': 'geojson',
      'data': {'type': 'FeatureCollection', 'features': <Object>[]},
    };
  }
  style['layers'] = _mountain(style['layers'] as List,
      dark: dark, calm: calm, hills: terrainPath != null, tiled: false);
  return jsonEncode(style);
}

/// The same layers for the 3D view, which gets its height lines as tiles.
Future<List<Object?>> mountainLayers3d(
        {required bool dark, bool calm = false}) async =>
    _mountain(
      jsonDecode(await rootBundle
          .loadString('assets/map/${dark ? 'dark' : 'light'}.json')) as List,
      dark: dark,
      calm: calm,
      hills: true,
      tiled: true,
    );

typedef _Colors = ({
  String ground, String wood, String green, String water, String text, String halo, String building,
  String line, String shadow, String lit,
});

const _Colors _day = (
  ground: '#F4F6F1', wood: '#CFE4BE', green: '#E2EED3', water: '#8CC8E4',
  text: '#14241C',
  halo: '#FFFFFF', building: '#CFD2CB', line: '#B4743F', shadow: '#3D5146',
  lit: '#FFFFFF',
);
const _Colors _night = (
  ground: '#0B0E0D', wood: '#14301F', green: '#14241C', water: '#154A63',
  text: '#F1F5F3',
  halo: '#000000', building: '#1B201E', line: '#8AA094', shadow: '#000000',
  lit: '#42514A',
);

/// Roads from far and from near: many small streets close together are only
/// noise, the same street in front of you is what you look for.
typedef _Roads = ({
  String highwayFar, String highway,
  String mainFar, String main, String mainEdgeFar, String mainEdge,
  String smallFar, String small, String edgeFar, String edge,
  String path, double pathWidth,
});

const _Roads _dayRoads = (
  highwayFar: '#FFFFFF', highway: '#FFFFFF',
  mainFar: '#FFFFFF', main: '#FFFFFF', mainEdgeFar: '#8B958F', mainEdge: '#8B958F',
  smallFar: '#FFFFFF', small: '#FFFFFF', edgeFar: '#C9CFCA', edge: '#8B958F',
  path: '#5D4A3A', pathWidth: 1.6,
);
const _Roads _dayCalm = (
  highwayFar: '#FFFFFF', highway: '#FFFFFF',
  mainFar: '#FBFCFA', main: '#FFFFFF', mainEdgeFar: '#DADFD8', mainEdge: '#CBD1CA',
  smallFar: '#F4F6F1', small: '#FDFDFC', edgeFar: '#EBEEE8', edge: '#D8DDD6',
  path: '#6B5644', pathWidth: 1.5,
);
const _Roads _nightRoads = (
  highwayFar: '#6B7570', highway: '#6B7570',
  mainFar: '#6B7570', main: '#6B7570', mainEdgeFar: '#0B0E0D', mainEdge: '#0B0E0D',
  smallFar: '#39413D', small: '#6B7570', edgeFar: '#0B0E0D', edge: '#0B0E0D',
  path: '#B4BEB9', pathWidth: 1.6,
);
const _Roads _nightCalm = (
  highwayFar: '#333B37', highway: '#3C4541',
  mainFar: '#232927', main: '#343C38', mainEdgeFar: '#0B0E0D', mainEdge: '#0B0E0D',
  smallFar: '#131716', small: '#3A443F', edgeFar: '#0B0E0D', edge: '#0B0E0D',
  path: '#A3AEA8', pathWidth: 1.5,
);

List<Object> _near(Object far, Object near, {double by = 14.2}) =>
    ['interpolate', ['linear'], ['zoom'], 12.2, far, by, near];

List<Object?> _mountain(List<Object?> layers,
    {required bool dark,
    required bool calm,
    required bool hills,
    required bool tiled}) {
  final c = dark ? _night : _day;
  final r = dark ? (calm ? _nightCalm : _nightRoads) : (calm ? _dayCalm : _dayRoads);
  final out = <Object?>[];
  var hillsIn = !hills;
  for (final l in layers) {
    final layer = Map<String, dynamic>.of(l! as Map<String, dynamic>);
    final id = layer['id'] as String, type = layer['type'] as String;
    final paint = Map<String, dynamic>.of(
        layer['paint'] as Map<String, dynamic>? ?? const {});
    if (id.startsWith('roads_') && !hillsIn) {
      hillsIn = true;
      out.addAll(_hillLayers(c, tiled: tiled));
    }
    switch (type) {
      case 'background':
        paint['background-color'] = c.ground;
      case 'fill':
        paint['fill-color'] = switch (id) {
          'earth' => c.ground,
          'water' => c.water,
          'buildings' => c.building,
          _ when id.contains('wood') || id.contains('park') => c.wood,
          _ => c.green,
        };
      case 'line' when id.startsWith('water'):
        paint['line-color'] = c.water;
      case 'line' when id.startsWith('roads'):
        final path = id.endsWith('_other');
        final small = id.contains('minor');
        paint['line-color'] = id.contains('casing')
            ? (small ? _near(r.edgeFar, r.edge) : _near(r.mainEdgeFar, r.mainEdge))
            : path
                ? r.path
                : small
                    ? _near(r.smallFar, r.small)
                    : id.contains('highway')
                        ? _near(r.highwayFar, r.highway)
                        : _near(r.mainFar, r.main);
        // Footpaths as on a paper map: dashed. Faint only from far: on a
        // mountain they are what you look for, calm roads or not.
        if (path) {
          paint['line-width'] = _near(0.6, r.pathWidth, by: 13.2);
          paint['line-opacity'] = _near(0.35, 1, by: 13.2);
          paint['line-dasharray'] = [3, 2];
        }
      case 'symbol':
        paint['text-color'] = c.text;
        paint['text-halo-color'] = c.halo;
        paint['text-halo-width'] = 1.5;
    }
    layer['paint'] = paint;
    out.add(layer);
  }
  return out;
}

List<Map<String, Object?>> _hillLayers(_Colors c, {required bool tiled}) => [
      {
        'id': 'hill-shade',
        'type': 'hillshade',
        'source': 'hills',
        'paint': {
          'hillshade-exaggeration': tiled ? 0.6 : 0.4,
          'hillshade-shadow-color': c.shadow,
          'hillshade-highlight-color': c.lit,
          'hillshade-accent-color': c.shadow,
        },
      },
      for (final big in [false, true])
        {
          'id': big ? 'hill-lines-big' : 'hill-lines',
          'type': 'line',
          'source': hillLinesSource,
          if (tiled) 'source-layer': 'lines',
          'filter': ['==', ['get', 'big'], big],
          'paint': {
            'line-color': c.line,
            'line-width': big ? 1.5 : 0.7,
            'line-opacity': 0.8,
          },
        },
    ];
