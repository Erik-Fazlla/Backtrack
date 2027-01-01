import 'dart:convert';
import 'dart:io';

import 'package:backtrack/app_services.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/features/map/mountain_style.dart';
import 'package:backtrack/features/record/record_screen.dart';
import 'package:backtrack/look.dart';
import 'package:backtrack/main.dart';
import 'package:backtrack/services/app_settings.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:backtrack/services/mini_maps.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final dir = Directory.systemTemp.createTempSync('bt_look');

  Future<(AppServices, AppSettings, int)> services() async {
    final repo = await JourneyRepo.open(inMemoryDatabasePath,
        factory: databaseFactoryFfi);
    final id = await repo.save(
        name: 'A rather long journey name for a small phone in the hand',
        categoryId: (await repo.categories()).first.id,
        points: [
          for (var k = 0; k < 40; k++)
            TrackPoint(
                lat: 38 + k * 0.001,
                lon: 23 + k * 0.001,
                accuracyM: 5,
                time: DateTime.utc(2026, 12, 1, 0, k * 20)),
        ]);
    final settings = AppSettings(File('${dir.path}/settings.json'));
    return (
      AppServices(
          recorder: Recorder(
              store: TrackStore(dir), positions: () => const Stream.empty()),
          repo: repo,
          settings: settings,
          showTiles: false),
      settings,
      id,
    );
  }

  testWidgets('every tab follows Light / Dark, also with large text',
      (t) async {
    await t.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final (s, settings, _) = (await t.runAsync(services))!;
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    // Large text on the phone must not break the cards.
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(BacktrackApp(services: s));
    await settle();
    Color ground(Finder f) =>
        Theme.of(t.element(f)).scaffoldBackgroundColor;
    final bar = find.byType(NavigationBar);
    expect(t.takeException(), isNull);
    await t.tap(find.text('Library'));
    await settle();
    expect(t.takeException(), isNull);
    final name = find.textContaining('A rather long');
    for (final style in [MapStyle.dark, MapStyle.light]) {
      await t.runAsync(() => settings.setMapStyle(style));
      await settle();
      final want = Look.of(dark: style == MapStyle.dark);
      expect(ground(name), want.scaffoldBackgroundColor);
      expect(ground(bar), want.scaffoldBackgroundColor);
    }

    await t.tap(find.text('Record'));
    await settle();
    expect(t.takeException(), isNull);
    expect(ground(find.byType(RecordScreen)),
        Look.of(dark: false).scaffoldBackgroundColor);
  });

  test('a small map without any map file still shows the trail', () async {
    final (s, _, id) = await services();
    final maps = MiniMaps(s.repo, null);
    final j = (await s.repo.list()).firstWhere((j) => j.id == id);
    final m = await maps.of(j);
    expect(m.trail.single.length, greaterThan(30));
    for (final (x, y) in m.trail.single) {
      expect(x, inInclusiveRange(0, 1));
      expect(y, inInclusiveRange(0, 1));
    }
    expect([m.streets, m.hills, m.bigHills], everyElement(isEmpty));
    expect(identical(await maps.of(j), m), isTrue, reason: 'made once');
  });

  test('map style: height lines under the roads, only with a height file',
      () async {
    Future<List<String>> ids(String? heights) async {
      final style = jsonDecode(await mountainStyle(
          mapPath: 'a b.pmtiles',
          terrainPath: heights,
          dark: true,
          load: (a) => File(a).readAsString())) as Map;
      return [for (final l in style['layers'] as List) l['id'] as String];
    }

    final with_ = await ids('h.pmtiles'), without = await ids(null);
    expect(without, isNot(contains('hill-lines')));
    expect(with_.length, without.length + 3);
    expect(with_.indexOf('hill-lines-big') + 1,
        with_.indexWhere((l) => l.startsWith('roads_')));
  });
}
