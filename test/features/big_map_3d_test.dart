import 'dart:convert';
import 'dart:io';

import 'package:backtrack/app_services.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/features/journeys/journeys_map_screen.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:backtrack/services/offline_maps.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The Map tab in 3D, with the page's side played by the test. Uses the real
/// files in maps/ (not in git); skipped where they are missing.
void main() {
  sqfliteFfiInit();
  final skip = !File('maps/greece.pmtiles').existsSync() ||
      !File('maps/greece-terrain.pmtiles').existsSync();

  testWidgets('2D to 3D and back: same place, tap a journey', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final messenger = t.binding.defaultBinaryMessenger;
    var viewId = -1;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,
        (c) async {
      if (c.method == 'create') {
        viewId = (c.arguments as Map)['id'] as int;
        messenger.setMockMethodCallHandler(
            MethodChannel('backtrack/terrain3d/$viewId'), (c) async {
          _asked.add(c);
          return null;
        });
        return 1;
      }
      if (c.method == 'resize') return {'width': 360.0, 'height': 600.0};
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views, null));

    final dir = Directory.systemTemp.createTempSync('bt_map3d');
    final (services, id) = (await t.runAsync(() async {
      final repo = await JourneyRepo.open(inMemoryDatabasePath,
          factory: databaseFactoryFfi);
      final id = await repo.save(
          name: 'Parnitha',
          categoryId: (await repo.categories()).first.id,
          points: [
            for (var k = 0; k < 5; k++)
              TrackPoint(
                  lat: 38.17 + k * 0.001,
                  lon: 23.72,
                  accuracyM: 5,
                  time: DateTime.utc(2026, 12, 1, 10, k)),
          ]);
      final maps = OfflineMaps(Directory('maps'));
      await maps.scan();
      return (
        AppServices(
            recorder: Recorder(
                store: TrackStore(dir), positions: () => const Stream.empty()),
            repo: repo,
            maps: maps,
            showTiles: false),
        id,
      );
    }))!;
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 150 && !done(); i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump();
      }
      expect(done(), isTrue);
    }

    Future<Object?> say(String method, Object? what) async {
      Object? answer;
      const codec = StandardMethodCodec();
      await t.runAsync(() => messenger.handlePlatformMessage(
              'backtrack/terrain3d/$viewId',
              codec.encodeMethodCall(MethodCall(method, what)), (d) {
            answer = d == null ? null : codec.decodeEnvelope(d);
          }));
      await t.pump();
      return answer;
    }

    List<String> ran() => [
          for (final c in _asked)
            if (c.method == 'run') c.arguments as String
        ];

    await t.pumpWidget(MaterialApp(home: JourneysMapScreen(services: services)));
    final empty = find.text('Saved journeys will appear here.');
    await until(() => empty.evaluate().isEmpty);
    final screen =
        t.state<JourneysMapScreenState>(find.byType(JourneysMapScreen));

    // London has a map at best, no heights.
    screen.show3dAt(
        const CameraPosition(target: LatLng(51.5, -0.12), zoom: 12));
    await t.pump();
    expect(find.textContaining('No heights for this place'), findsOneWidget);
    expect(find.text('3D'), findsOneWidget);

    screen.show3dAt(const CameraPosition(
        target: LatLng(38.17, 23.72), zoom: 13, bearing: 40));
    await until(() => _asked.any((c) => c.method == 'open'));
    expect(find.text('2D'), findsOneWidget);
    expect((await say('file', '/map3d/index.html') as Map)['status'], 200);

    await say('message', jsonEncode({'loaded': true}));
    await until(() => ran().isNotEmpty);
    final show = ran().single;
    expect(show, startsWith('showJourneys('));
    final scene =
        jsonDecode(show.substring('showJourneys('.length, show.length - 1))
            as Map;
    expect(scene['at'],
        {'center': [23.72, 38.17], 'zoom': 13.0, 'bearing': 40.0});
    expect((scene['journeys'] as Map)['features'], hasLength(1));

    await say('message', jsonEncode({'ready': true}));
    await say('message', jsonEncode({'tapped': [id]}));
    expect(find.text('Parnitha'), findsOneWidget);
    expect(ran().last, 'pick($id)');
    await say('message', jsonEncode({
      'at': {'lat': 38.2, 'lon': 23.7, 'zoom': 12, 'bearing': 0}
    }));

    await t.tap(find.byKey(const Key('map_3d')));
    await t.pump();
    expect(find.text('3D'), findsOneWidget);
    expect(find.byType(AndroidView), findsNothing);
    expect(find.text('Parnitha'), findsOneWidget, reason: 'still picked');
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
  }, skip: skip);
}

final _asked = <MethodCall>[];
