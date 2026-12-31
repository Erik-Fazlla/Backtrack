import 'dart:math' as math;

import '../../core/geo.dart';
import '../../core/route.dart';

/// Where the map looks: centre, zoom, and which compass direction is up.
typedef MapView = ({double lat, double lon, double zoom, double bearing});

/// The world is 512 px wide at zoom 0 in the native engine.
const _world = 512.0;

double _x(double lon) => (lon + 180) / 360;
double _y(double lat) {
  final s = math.sin(lat * math.pi / 180);
  return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
}

double _lat(double y) =>
    (2 * math.atan(math.exp((0.5 - y) * 2 * math.pi)) - math.pi / 2) *
    180 /
    math.pi;

/// The closest view that shows every point inside a [width] x [height] map
/// with [padding] on each side, for a map turned to [bearing].
MapView fitView(
  List<TrackPoint> points, {
  required double width,
  required double height,
  double padding = 48,
  double maxZoom = 18,
  double bearing = 0,
}) {
  // Turn the points the way the screen is turned, then box them.
  final a = -bearing * math.pi / 180;
  final c = math.cos(a), s = math.sin(a);
  var minU = double.infinity, maxU = -double.infinity;
  var minV = double.infinity, maxV = -double.infinity;
  for (final p in points) {
    final x = _x(p.lon), y = _y(p.lat);
    final u = x * c - y * s, v = x * s + y * c;
    minU = math.min(minU, u);
    maxU = math.max(maxU, u);
    minV = math.min(minV, v);
    maxV = math.max(maxV, v);
  }
  double zoomFor(double span, double room) => span <= 0
      ? maxZoom
      : math.log(math.max(room, 1) / (span * _world)) / math.ln2;
  final zoom = math
      .min(zoomFor(maxU - minU, width - 2 * padding),
          zoomFor(maxV - minV, height - 2 * padding))
      .clamp(0.0, maxZoom);
  final u = (minU + maxU) / 2, v = (minV + maxV) / 2;
  final x = u * c + v * s, y = -u * s + v * c;
  return (lat: _lat(y), lon: x * 360 - 180, zoom: zoom, bearing: bearing);
}

/// Points already saved while recording go to the map in blocks of this many,
/// so a long trail is not sent again for every new point.
const trailBlock = 50;

/// How many points of a growing trail belong to the fixed part.
int settledCount(int length) => length ~/ trailBlock * trailBlock;

List<double> lonLat(TrackPoint p) => [p.lon, p.lat];

Map<String, dynamic> featureCollection(List<Map<String, dynamic>> features) =>
    {'type': 'FeatureCollection', 'features': features};

/// Going and returning parts in their own colour. With [twoWay] each keeps to
/// its right, like traffic: on a path walked both ways they lie side by side.
Map<String, dynamic> routeGeoJson(
  List<TrackPoint> points,
  List<RouteLeg> legs, {
  required String out,
  required String back,
  required double width,
  required bool twoWay,
}) =>
    featureCollection([
      for (final isBack in [false, true])
        if (legLines(points, legs, back: isBack) case final lines
            when lines.isNotEmpty)
          {
            'type': 'Feature',
            'properties': {
              'color': isBack ? back : out,
              'width': twoWay ? width * 0.85 : width,
              'edge': width + 3,
              'offset': twoWay ? width * 0.5 : 0,
            },
            'geometry': {
              'type': 'MultiLineString',
              'coordinates': [
                for (final l in lines) [for (final p in l) lonLat(p)],
              ],
            },
          },
      // Not recorded: dashed, so it does not look like a path to follow.
      if (gapLines(points) case final gaps when gaps.isNotEmpty)
        {
          'type': 'Feature',
          'properties': {
            'gap': true,
            'color': gapColor,
            'width': width * 0.6,
            'edge': width + 1,
            'offset': 0,
          },
          'geometry': {
            'type': 'MultiLineString',
            'coordinates': [
              for (final g in gaps) [for (final p in g) lonLat(p)],
            ],
          },
        },
    ]);

const gapColor = '#34495E';

Map<String, dynamic> pointFeature(
        TrackPoint p, Map<String, dynamic> properties) =>
    {
      'type': 'Feature',
      'properties': properties,
      'geometry': {'type': 'Point', 'coordinates': lonLat(p)},
    };

Map<String, dynamic> lineFeature(List<TrackPoint> points) => {
      'type': 'Feature',
      'properties': <String, dynamic>{},
      'geometry': {
        'type': 'LineString',
        'coordinates': [for (final p in points) lonLat(p)],
      },
    };

/// Phones claim 3 m while the position is 9 to 11 m off for a minute on end
/// (walk of 2026-12-31, between houses). The circle must not promise that.
const minAccuracyShownM = 10.0;

/// Circle of [p]'s GPS accuracy, in real metres.
Map<String, dynamic> accuracyGeoJson(TrackPoint? p) {
  if (p == null || !p.accuracyM.isFinite || p.accuracyM <= 0) {
    return featureCollection(const []);
  }
  const metresPerDegree = 111320.0;
  final dLat = math.max(minAccuracyShownM, p.accuracyM) / metresPerDegree;
  final dLon = dLat / math.cos(p.lat * math.pi / 180);
  return featureCollection([
    {
      'type': 'Feature',
      'properties': <String, dynamic>{},
      'geometry': {
        'type': 'Polygon',
        'coordinates': [
          [
            for (var i = 0; i <= 48; i++)
              [
                p.lon + dLon * math.sin(i % 48 * math.pi / 24),
                p.lat + dLat * math.cos(i % 48 * math.pi / 24),
              ],
          ],
        ],
      },
    },
  ]);
}
