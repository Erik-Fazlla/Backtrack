import 'dart:io';

import 'package:backtrack/app_services.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/features/journeys/journeys_map_screen.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('overlapping journeys: card steps through and closes',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('bt_map');
    final (rec, repo, ids) = (await tester.runAsync(() async {
      final repo = await JourneyRepo.open(inMemoryDatabasePath,
          factory: databaseFactoryFfi);
      final cat = (await repo.categories()).first.id;
      final ids = [
        for (final (i, name) in ['Morning', 'Evening'].indexed)
          await repo.save(name: name, categoryId: cat, points: [
            for (var k = 0; k < 3; k++)
              TrackPoint(
                  lat: 38 + k * 0.001,
                  lon: 23,
                  accuracyM: 5,
                  time: DateTime.utc(2026, 12, 1 + i, 10, k)),
          ]),
      ];
      return (
        Recorder(store: TrackStore(dir), positions: () => const Stream.empty()),
        repo,
        ids
      );
    }))!;
    await tester.pumpWidget(MaterialApp(
        home: JourneysMapScreen(
            services:
                AppServices(recorder: rec, repo: repo, showTiles: false))));
    // Loading takes longer on a busy PC: wait for it, up to 3 s.
    final empty = find.text('Saved journeys will appear here.');
    for (var i = 0; i < 8 || (i < 100 && empty.evaluate().isNotEmpty); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
    expect(find.text('Saved journeys will appear here.'), findsNothing);

    final screen = tester
        .state<JourneysMapScreenState>(find.byType(JourneysMapScreen));
    screen.onJourneysTapped(ids);
    await tester.pump();
    expect(find.text('Evening'), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('3D'), findsNothing, reason: 'no height file here');

    await tester.tap(find.byTooltip('Next journey here'));
    await tester.pump();
    expect(find.text('Morning'), findsOneWidget);
    expect(find.text('Evening'), findsNothing);

    await tester.tap(find.byTooltip('Show all journeys again'));
    await tester.pump();
    expect(find.text('Morning'), findsNothing);
  });
}
