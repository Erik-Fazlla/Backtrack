import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:backtrack/app_services.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/main.dart';
import 'package:backtrack/services/app_settings.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:backtrack/services/recorder.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Every screen of a walk says what is going on and whether you are warned.
/// With the folder in SHOTS it also saves a picture of each one.
void main() {
  sqfliteFfiInit();
  final shots = Platform.environment['SHOTS'];

  Future<void> fonts() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    if (shots == null || root == null) return;
    final dir = '$root/bin/cache/artifacts/material_fonts';
    for (final (family, files) in [
      ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
      ('FlutterTest', ['Roboto-Medium.ttf']),
      ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ]) {
      final l = FontLoader(family);
      for (final f in files) {
        final b = File('$dir/$f').readAsBytesSync();
        l.addFont(Future.value(ByteData.sublistView(b)));
      }
      await l.load();
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (shots == null) return;
    await t.runAsync(() async {
      final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
      final img = await layer.toImage(
          Offset.zero & (t.view.physicalSize), pixelRatio: 1);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  for (final (label, full, scale) in [
    ('normal', false, 1.0),
    ('full map', true, 1.0),
    ('large text', false, 1.5),
  ]) {
    testWidgets('a whole walk, $label', (t) async {
      await t.runAsync(fonts);
      final k = shots == null ? 1.0 : 2.0;
      t.view
        ..physicalSize = Size(393 * k, 851 * k)
        ..devicePixelRatio = k
        ..padding = FakeViewPadding(top: 40 * k, bottom: 24 * k);
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);

      final dir = Directory.systemTemp.createTempSync('bt_clear');
      final gps = StreamController<TrackPoint>.broadcast(sync: true);
      var s = 0;
      final t0 = DateTime.now().toUtc();
      void go(int n0, int n1, {double east = 0}) {
        final d = n1 >= n0 ? 1 : -1;
        for (var n = n0; n != n1; n += d) {
          gps.add(TrackPoint(
              lat: 38 + n * 6 / 111195,
              lon: 23.7 + east / 87600,
              accuracyM: 4,
              speedMps: 1.4,
              time: t0.add(Duration(seconds: 4 * s++))));
        }
      }

      final rec =
          Recorder(store: TrackStore(dir), positions: () => gps.stream);
      final repo = (await t.runAsync(() => JourneyRepo.open(
          inMemoryDatabasePath,
          factory: databaseFactoryFfi)))!;
      final file = File('${dir.path}/settings.json');
      final settings = AppSettings(file);
      await t.runAsync(settings.load);
      if (full) await t.runAsync(() => settings.setFullMap(true));
      final services = AppServices(
        recorder: rec,
        repo: repo,
        settings: settings,
        follower: TrailFollower(positions: () => gps.stream),
        showTiles: false,
      );
      Future<void> settle() async {
        // Files are written for real in between.
        for (var i = 0; i < 8; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> tap(String key) async {
        await t.tap(find.byKey(Key(key)));
        await settle();
      }

      final name = label.replaceAll(' ', '_');
      await t.pumpWidget(BacktrackApp(services: services));
      await settle();
      // Shown once, before the first walk.
      expect(find.text('How Backtrack works'), findsOneWidget);
      await shot(t, '${name}_0_how');
      await t.ensureVisible(find.byKey(const Key('how_ok')));
      await settle();
      // Clear of the phone's own buttons.
      expect(t.getRect(find.byKey(const Key('how_ok'))).bottom,
          lessThanOrEqualTo(851 - 24));
      await tap('how_ok');
      expect(find.text('How Backtrack works'), findsNothing);
      expect(settings.firstRun, isFalse);

      await tap('record');
      for (var i = 0; i < 50 && !rec.active; i++) {
        await settle(); // the files are slow on a busy computer
      }
      // Standing at the start until the GPS has settled.
      for (var i = 0; i < 10; i++) {
        go(0, 1);
      }
      go(0, 40);
      await settle();
      expect(find.text('Recording · warnings off'), findsOneWidget);
      expect(find.byKey(const Key('line_key')), findsNothing);
      await shot(t, '${name}_1_recording');

      await tap('stop');
      expect(find.textContaining('Just resting?'), findsOneWidget);
      await shot(t, '${name}_2_stop');
      await t.tap(find.widgetWithText(FilledButton, 'Stop').last);
      await settle();
      expect(find.text('Stopped · not recording'), findsOneWidget);
      expect(find.text('Go further'), findsOneWidget);
      await shot(t, '${name}_3_stopped');

      await tap('continue_recording');
      for (var i = 0; i < 50 && !rec.active; i++) {
        await settle();
      }
      // Standing until the position is back.
      for (var i = 0; i < 10; i++) {
        go(40, 41);
      }
      go(40, 60);
      await settle();
      expect(find.text('Recording · warnings off'), findsOneWidget);

      await tap('take_me_back');
      go(60, 40);
      await settle();
      expect(find.byKey(const Key('warnings_on')), findsOneWidget);
      expect(find.text('Different way back'), findsNothing);
      await shot(t, '${name}_4_guiding');

      await t.tap(find.byTooltip('Back'));
      await settle();
      expect(find.text('Taking you back · warnings on'), findsOneWidget);
      await shot(t, '${name}_5_back_on_record');

      await tap('new_destination');
      go(40, 35, east: 20);
      await settle();
      expect(find.text('Recording · warnings off'), findsOneWidget);
      await shot(t, '${name}_6_new_destination');

      await t.pumpWidget(const SizedBox());
      unawaited(services.follower.stop());
      unawaited(rec.stop());
      await settle();
    });
  }

  testWidgets('the ? button opens it again', (t) async {
    final dir = Directory.systemTemp.createTempSync('bt_how');
    final repo = (await t.runAsync(() => JourneyRepo.open(inMemoryDatabasePath,
        factory: databaseFactoryFfi)))!;
    await t.pumpWidget(BacktrackApp(
        services: AppServices(
            recorder: Recorder(
                store: TrackStore(dir), positions: () => const Stream.empty()),
            repo: repo,
            settings: AppSettings(File('${dir.path}/settings.json')),
            showTiles: false)));
    await t.pump();
    expect(find.text('How Backtrack works'), findsNothing);
    await t.tap(find.byKey(const Key('how_it_works')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('How Backtrack works'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
