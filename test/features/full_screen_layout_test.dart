import 'dart:async';
import 'dart:io';

import 'package:backtrack/app_services.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/features/follow/follow_screen.dart';
import 'package:backtrack/features/record/record_screen.dart';
import 'package:backtrack/services/app_settings.dart';
import 'package:backtrack/services/gps_monitor.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Nothing floating on the full-screen map may cover anything else.
void main() {
  sqfliteFfiInit();
  final t0 = DateTime.utc(2026, 12, 24);
  TrackPoint at(int i) => TrackPoint(
      lat: 38 + i * 0.0002,
      lon: 23.7,
      accuracyM: 5,
      time: t0.add(Duration(seconds: i * 10)));

  void expectApart(WidgetTester t, Map<String, Finder> parts) {
    final rects = {
      for (final e in parts.entries) e.key: t.getRect(e.value),
    };
    final names = rects.keys.toList();
    for (var i = 0; i < names.length; i++) {
      for (var j = i + 1; j < names.length; j++) {
        final a = rects[names[i]]!, b = rects[names[j]]!;
        expect(a.overlaps(b), isFalse,
            reason: '${names[i]} $a covers ${names[j]} $b');
      }
    }
    for (final e in rects.entries) {
      expect(e.value.top, greaterThanOrEqualTo(40), reason: e.key);
      expect(e.value.bottom, lessThanOrEqualTo(800 - 48), reason: e.key);
    }
  }

  Future<(AppServices, Recorder)> services(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(360, 800)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: 40, bottom: 48);
    addTearDown(t.view.reset);
    final dir = Directory.systemTemp.createTempSync('bt_full');
    final gps = GpsMonitor(
      positions: () =>
          Stream<TrackPoint>.error(const LocationServiceDisabledException()),
      hasPermission: () async => true,
      serviceEnabled: () => const Stream<bool>.empty(),
    );
    final store = TrackStore(dir);
    final rec = Recorder(store: store, positions: () => const Stream.empty());
    final repo = (await t.runAsync(() => JourneyRepo.open(inMemoryDatabasePath,
        factory: databaseFactoryFfi)))!;
    final settings = AppSettings(File('${dir.path}/settings.json'));
    await t.runAsync(() => settings.setFullMap(true));
    await gps.start();
    return (
      AppServices(
          recorder: rec,
          repo: repo,
          settings: settings,
          gps: gps,
          showTiles: false),
      rec
    );
  }

  testWidgets('Record, location off', (t) async {
    final (s, rec) = await services(t);
    await t.pumpWidget(MaterialApp(
        home: RecordScreen(
            recorder: rec, settings: s.settings, services: s, showTiles: false)));
    await t.pump();
    await t.pump();
    expect(find.textContaining('Location is off'), findsOneWidget);
    expectApart(t, {
      'settings': find.byKey(const Key('settings')),
      'exit full screen': find.byKey(const Key('full_map_toggle')),
      'hint': find.textContaining('until GPS is green'),
      'pill': find.byKey(const Key('gps_pill')),
      'back to me': find.byTooltip('Back to me'),
      'stats': find.byKey(const Key('full_stats')),
      'record': find.byKey(const Key('record')),
    });
  });

  testWidgets('Follow', (t) async {
    final (s, _) = await services(t);
    final fixes = StreamController<TrackPoint>();
    await t.pumpWidget(MaterialApp(
        home: FollowScreen(
            services: s,
            trail: [for (var i = 0; i < 20; i++) at(i)],
            title: 'Walk',
            positions: () => fixes.stream)));
    await t.pump();
    await t.pump();
    expectApart(t, {
      'back': find.byType(BackButton),
      'exit full screen': find.byTooltip('Exit full screen'),
      'back to me': find.byTooltip('Back to me'),
      'panel': find.byType(SegmentedButton<bool>),
    });
    await t.pumpWidget(const SizedBox());
  });
}
