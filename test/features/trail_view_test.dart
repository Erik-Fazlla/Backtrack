import 'dart:math' as math;

import 'package:backtrack/core/elevation.dart';
import 'package:backtrack/core/drawn_once.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/route.dart';
import 'package:backtrack/features/journeys/elevation_chart.dart';
import 'package:backtrack/features/map/map_compass.dart';
import 'package:backtrack/features/map/map_geometry.dart';
import 'package:backtrack/features/map/trail_view.dart';
import 'package:backtrack/services/heading_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TrackPoint p(double lat, double lon, {double acc = 5}) => TrackPoint(
    lat: lat, lon: lon, accuracyM: acc, time: DateTime.utc(2026, 12, 24));

/// Screen position of [q] in a map of [size] showing [v].
Offset onScreen(MapView v, TrackPoint q, Size size) {
  double y(double lat) => math.log(math.tan(math.pi / 4 + lat * math.pi / 360));
  final world = 512 * math.pow(2, v.zoom);
  final dx = (q.lon - v.lon) / 360 * world;
  final dy = -(y(q.lat) - y(v.lat)) / (2 * math.pi) * world;
  final a = -v.bearing * math.pi / 180;
  return Offset(
    size.width / 2 + dx * math.cos(a) - dy * math.sin(a),
    size.height / 2 + dx * math.sin(a) + dy * math.cos(a),
  );
}

void main() {
  group('fitView', () {
    const size = Size(400, 700);
    final trail = [p(38.10, 23.70), p(38.18, 23.74), p(38.12, 23.80)];

    for (final bearing in [0.0, 40.0, 200.0]) {
      test('whole trail inside the padding, turned $bearing', () {
        final v = fitView(trail,
            width: size.width, height: size.height, bearing: bearing);
        final at = [for (final q in trail) onScreen(v, q, size)];
        for (final o in at) {
          expect(o.dx, inInclusiveRange(47.9, 352.1));
          expect(o.dy, inInclusiveRange(47.9, 652.1));
        }
        // As close as it can be: the trail touches the padding somewhere.
        final slack = [
          for (final o in at) ...[
            o.dx - 48, 352 - o.dx, o.dy - 48, 652 - o.dy //
          ]
        ].reduce(math.min);
        expect(slack, closeTo(0, 0.2));
      });
    }

    test('one spot: closest allowed zoom, centred', () {
      final v = fitView([p(38, 23)], width: 400, height: 700, maxZoom: 17);
      expect(v.zoom, 17);
      expect(v.lat, closeTo(38, 1e-6));
      expect(v.lon, closeTo(23, 1e-6));
    });
  });

  test('accuracy circle is that many metres wide', () {
    final f = accuracyGeoJson(p(38, 23, acc: 20))['features'] as List;
    final ring = (((f.single as Map)['geometry'] as Map)['coordinates']
        as List).single as List;
    for (final c in ring.cast<List<double>>()) {
      expect(distanceBetween(p(38, 23), p(c[1], c[0])), closeTo(20, 0.3));
    }
    expect(ring.first, ring.last);
  });

  test('a growing trail is sent in blocks', () {
    expect([0, 49, 50, 149].map(settledCount), [0, 0, 50, 100]);
  });

  test('a new way walked on the way back has its own colour', () {
    final pts = [for (var i = 0; i < 6; i++) p(38 + i * 0.001, 23)];
    const legs = [RouteLeg(0, back: false), RouteLeg(4, back: true)];
    final f = routeGeoJson(drawnOnce(pts, legs),
        out: '#00f', back: '#0f0', width: 6)['features'] as List;
    final props = [for (final x in f) (x as Map)['properties'] as Map];
    expect(props.map((x) => x['color']), ['#00f', '#0f0']);
    List line(int i) =>
        (((f[i] as Map)['geometry'] as Map)['coordinates'] as List).single
            as List;
    expect(line(1).first, line(0).last);
  });

  test('what was not recorded is a separate, dashed line', () {
    final pts = [for (var i = 0; i < 6; i++) p(38 + i * 0.001, 23)];
    pts[3] = pts[3].afterGap();
    final f = routeGeoJson(drawnOnce(pts, RouteLeg.single),
        gaps: gapLines(pts),
        out: '#00f', back: '#0f0', width: 6)['features'] as List;
    List lines(int i) =>
        ((f[i] as Map)['geometry'] as Map)['coordinates'] as List;
    expect(lines(0).map((l) => (l as List).length), [3, 3]);
    expect(((f[1] as Map)['properties'] as Map)['gap'], isTrue);
    expect(lines(1).single, [lonLat(pts[2]), lonLat(pts[3])]);
  });

  test('altitude chart in parts has no gaps', () {
    final prof = [
      for (var i = 0; i <= 10; i++) ProfilePoint(i * 100.0, 50.0 + i)
    ];
    const a = Color(0xFF0000FF), b = Color(0xFF00FF00);
    final s =
        ElevationChart.split(prof, const [(0, a), (450, b), (700, a)], b);
    expect(s.map((x) => x.$1), [a, b, a]);
    expect(s[0].$2.last, same(s[1].$2.first));
    expect(s[1].$2.last, same(s[2].$2.first));
    expect(s.last.$2.last, same(prof.last));
    expect(ElevationChart.split(prof, const [], a).single.$2, prof);
  });

  group('compass', () {
    late TrailViewController map;
    late HeadingService heading;
    setUp(() => map = TrailViewController());
    tearDown(() => map.dispose());

    Future<void> show(WidgetTester t, {required bool turnWithMe}) async {
      heading = HeadingService(source: () => Stream.value((90.0, 10.0)));
      addTearDown(heading.dispose);
      await t.pumpWidget(MaterialApp(
        home: MapCompass(
            map: map, heading: heading, turnWithMeEnabled: turnWithMe),
      ));
      heading.start();
      await t.pump();
    }

    final button = find.byKey(const Key('map_compass'));

    testWidgets('hidden facing north; tap turns the map back', (t) async {
      await show(t, turnWithMe: false);
      expect(button, findsNothing);
      map.rotate(35);
      await t.pump();
      await t.tap(button);
      await t.pump();
      expect(map.bearing.value, 0);
      expect(button, findsNothing);
      map.rotate(359.8); // as good as north
      await t.pump();
      expect(button, findsNothing);
    });

    testWidgets('turn with me follows the phone until twisted', (t) async {
      await show(t, turnWithMe: true);
      await t.tap(button);
      await t.pump();
      expect(map.bearing.value, 90);
      map.twisted.fire();
      await t.pump();
      expect(find.byTooltip('Tap to face north'), findsOneWidget);
      await t.tap(button);
      expect(map.bearing.value, 0);
      await t.pump();
    });
  });
}
