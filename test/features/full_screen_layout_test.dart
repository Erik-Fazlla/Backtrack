import 'dart:async';
import 'dart:io';

import 'package:backtrack/app_services.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/features/follow/follow_screen.dart';
import 'package:backtrack/features/record/record_screen.dart';
import 'package:backtrack/services/app_settings.dart';
import 'package:backtrack/features/map/trail_view.dart';
import 'package:backtrack/services/gps_monitor.dart';
import 'package:backtrack/services/heading_service.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/look.dart';
import 'package:backtrack/main.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:backtrack/services/trail_follower.dart';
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

  Future<(AppServices, Recorder)> services(WidgetTester t,
      {TrailFollower? follower, HeadingService? heading, Stream<TrackPoint> Function()? gpsFixes}) async {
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
    final rec = Recorder(store: store, positions: gpsFixes ?? () => const Stream.empty());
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
          follower: follower,
          heading: heading,
          showTiles: false),
      rec
    );
  }

  testWidgets('Record, location off', (t) async {
    final (s, rec) = await services(t);
    await t.pumpWidget(MaterialApp(
        builder: (_, c) => Look(services: s, child: c!),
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

  final trail = [for (var i = 0; i < 20; i++) at(i)];
  // Walks east, away from the trail's end, one step a second.
  void walkOff(StreamController<TrackPoint> gps, int metres) {
    for (var i = 0; i <= metres; i++) {
      gps.add(TrackPoint(
          lat: trail.last.lat,
          lon: 23.7 + i / 87600,
          accuracyM: 4,
          time: t0.add(Duration(seconds: i))));
    }
  }

  testWidgets('Follow, off the trail', (t) async {
    final fixes = StreamController<TrackPoint>.broadcast(sync: true);
    final (s, _) = await services(t,
        follower: TrailFollower(positions: () => fixes.stream));
    await t.pumpWidget(MaterialApp(
        builder: (_, c) => Look(services: s, child: c!),
        home: FollowScreen(services: s, trail: trail, title: 'Walk')));
    await t.pump();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expectApart(t, {
      'note about the buzz': find.byKey(const Key('warnings_on')),
      'spoken directions': find.byKey(const Key('voice')),
      'direction': find.byType(SegmentedButton<bool>),
      'stop': find.byKey(const Key('stop_guiding')),
    });
    await t.pump(const Duration(seconds: 6));
    await t.pump(const Duration(seconds: 6));
    await t.pump(const Duration(seconds: 1));
    walkOff(fixes, 45);
    await t.pump();
    await t.pump();
    expect(find.textContaining('Off trail:'), findsOneWidget);
    expectApart(t, {
      'back': find.byType(BackButton),
      'exit full screen': find.byTooltip('Exit full screen'),
      'banner': find.byKey(const Key('off_trail_banner')),
      'back to me': find.byTooltip('Back to me'),
      'direction': find.byType(SegmentedButton<bool>),
      'stop': find.byKey(const Key('stop_guiding')),
    });
    await t.tap(find.byKey(const Key('stop_guiding')));
    // Closing the GPS stream needs the real event loop.
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    await t.pump();
    expect(s.follower.active, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  for (final full in [true, false]) {
    testWidgets('two peaks with the buttons, full screen: $full', (t) async {
      final fixes = StreamController<TrackPoint>.broadcast(sync: true);
      final (s, rec) = await services(t,
          follower: TrailFollower(positions: () => fixes.stream),
          gpsFixes: () => fixes.stream);
      await t.runAsync(() => s.settings!.setFullMap(full));
      var sec = 0;
      void walk(double n0, double e0, double n, double e) {
        for (var i = 1; i <= 100; i++) {
          fixes.add(TrackPoint(
              lat: 38 + (n0 + (n - n0) * i / 100) / 111195,
              lon: 23.7 + (e0 + (e - e0) * i / 100) / 87600,
              accuracyM: 4,
              speedMps: 1.4,
              time: t0.add(Duration(seconds: sec++))));
        }
      }

      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)));
          await t.pump(const Duration(milliseconds: 300));
        }
      }

      final back = find.byKey(const Key('take_me_back'));
      final fresh = find.byKey(const Key('new_destination'));
      final stop = find.byKey(const Key('stop'));

      await t.pumpWidget(MaterialApp(
        builder: (_, c) => Look(services: s, child: c!),
        home: AppShell(services: s)));
      await t.runAsync(() => rec.start(gpsReady: true));
      walk(0, 0, 200, 0);
      await settle();
      expectApart(t, {'take me back': back, 'stop': stop});

      await t.tap(back);
      await settle();
      expect(s.guidingHome, isTrue);
      expect(find.byType(SegmentedButton<bool>), findsNothing);
      walk(200, 0, 100, 0);
      await t.pump(const Duration(seconds: 6));
      await settle();
      expectApart(t, {
        'new destination': fresh,
        'stop': find.byKey(const Key('stop_guiding')),
      });

      await t.tap(fresh);
      await settle();
      expect(find.byType(FollowScreen), findsNothing);
      expect(find.text('Recording · warnings off'), findsOneWidget);
      expect((rec.state, s.follower.active), (RecState.recording, false));
      walk(100, 0, 100, 150);
      await t.pump(const Duration(seconds: 7));
      await settle();

      // Turn back, then leave the guiding screen: same choice on Record.
      await t.tap(back);
      await settle();
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pump(const Duration(seconds: 6));
      await settle();
      expect(back, findsNothing);
      expectApart(t, {
        'new destination': fresh,
        'stop': stop,
        'bar': find.textContaining('Guiding you'),
      });

      walk(100, 150, 100, 0);
      walk(100, 0, 0, 0);
      await settle();
      expect(rec.state, RecState.stopped);
      expect(rec.legs.length, 4);
      expect(find.byKey(const Key('follow_bar')), findsNothing);
      expect(back, findsNothing, reason: 'already there');
      expect(find.byKey(const Key('save_journey')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('after Stop: go on with the same journey', (t) async {
    final fixes = StreamController<TrackPoint>.broadcast();
    final (s, rec) = await services(t, gpsFixes: () => fixes.stream);
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(MaterialApp(
        builder: (_, c) => Look(services: s, child: c!),
        home: AppShell(services: s)));
    await t.runAsync(() => rec.start(gpsReady: true));
    final from = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    for (var i = 0; i <= 60; i++) {
      fixes.add(TrackPoint(
          lat: 38 + i * 1.4 / 111195,
          lon: 23.7,
          accuracyM: 4,
          speedMps: 1.4,
          time: from.add(Duration(seconds: i))));
    }
    await settle();
    unawaited(rec.stop());
    await settle();
    expectApart(t, {
      'back': find.byKey(const Key('take_me_back')),
      'continue': find.byKey(const Key('continue_recording')),
      'save': find.byKey(const Key('save_journey')),
      'new': find.byKey(const Key('record')),
      'stats': find.byKey(const Key('full_stats')),
    });
    // An unsaved walk is not thrown away by one tap.
    await t.tap(find.byKey(const Key('record')));
    await settle();
    expect(find.byKey(const Key('confirm_new')), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await settle();
    expect(rec.state, RecState.stopped);

    await t.tap(find.byKey(const Key('continue_recording')));
    await settle();
    expect(rec.state, RecState.recording);
    expect(rec.goingBack, isFalse);
    unawaited(rec.stop());
    await settle();
    await t.tap(find.byKey(const Key('take_me_back')));
    await settle();
    expect(rec.state, RecState.recording);
    expect(s.guidingHome, isTrue);
    expect(find.byKey(const Key('new_destination')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    unawaited(s.follower.stop());
    unawaited(rec.stop());
    await settle();
  });

  testWidgets('leaving the guiding screen keeps guiding', (t) async {
    final fixes = StreamController<TrackPoint>.broadcast(sync: true);
    final (s, _) = await services(t,
        follower: TrailFollower(positions: () => fixes.stream));
    await t.pumpWidget(MaterialApp(
        builder: (_, c) => Look(services: s, child: c!),
        home: AppShell(services: s)));
    await t.pump();
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(
        builder: (_) =>
            FollowScreen(services: s, trail: trail, title: 'Walk')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    nav.pop();
    await t.pump();
    await t.pump(const Duration(seconds: 6));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 6));
    await t.pump(const Duration(seconds: 1));
    expect(s.follower.active, isTrue);
    expect(find.byKey(const Key('follow_bar')), findsOneWidget);
    walkOff(fixes, 45);
    await t.pump();
    expect(find.textContaining('Off trail,'), findsOneWidget);
    expectApart(t, {
      'record': find.byKey(const Key('record')),
      'stop': find.text('Stop'),
    });
    await t.tap(find.text('Stop'));
    // Closing the GPS stream needs the real event loop.
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    await t.pump();
    expect(s.follower.active, isFalse);
    expect(find.byKey(const Key('follow_bar')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('turning the phone turns the arrow, without redrawing the map',
      (t) async {
    final fixes = StreamController<TrackPoint>.broadcast(sync: true);
    final compass = StreamController<(double?, double?)>.broadcast(sync: true);
    final heading = HeadingService(source: () => compass.stream)..start();
    final (svc, _) = await services(t,
        heading: heading,
        follower: TrailFollower(positions: () => fixes.stream));
    await t.pumpWidget(MaterialApp(
        home: FollowScreen(
            services: svc,
            trail: [for (var i = 0; i < 20; i++) at(i)],
            title: 'Back to start')));
    await t.pump();
    fixes.add(at(10));
    compass.add((0, 15));
    // Let the panel find its height first.
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    final map = t.widget(find.byType(TrailView));
    final arrow = t.widget(find.ancestor(
        of: find.byKey(const Key('guide_arrow')),
        matching: find.byType(Transform)).first);
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    compass.add((120, 15));
    await t.pump();
    expect(t.widget(find.byType(TrailView)), same(map));
    expect(
        t.widget(find.ancestor(
            of: find.byKey(const Key('guide_arrow')),
            matching: find.byType(Transform)).first),
        isNot(same(arrow)));
    await t.pumpWidget(const SizedBox());
    unawaited(svc.follower.stop());
    await t.pump();
    heading.dispose();
  });
}
