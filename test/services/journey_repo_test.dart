import 'dart:io';

import 'package:backtrack/core/elevation.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/route.dart';
import 'package:backtrack/services/journey_repo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const m = 1 / 111195.0;

List<TrackPoint> walk(int metres, {double startLat = 38, int startSec = 0,
    double alt0 = 100, double climbPerM = 0}) => [
      for (var i = 0; i <= metres; i += 5)
        TrackPoint(
          lat: startLat + i * m,
          lon: 23.7,
          accuracyM: 3,
          altitudeM: alt0 + i * climbPerM,
          time: DateTime.utc(2026, 11, 20).add(Duration(seconds: startSec + i)),
        ),
    ];

void main() {
  sqfliteFfiInit();
  late JourneyRepo repo;

  setUp(() async {
    repo = await JourneyRepo.open(inMemoryDatabasePath,
        factory: databaseFactoryFfi);
  });
  tearDown(() => repo.close());

  test('seeds the default categories with colours', () async {
    final cats = await repo.categories();
    expect(cats.map((c) => c.name),
        ['Run', 'Hike', 'Walk', 'Bike', 'Other']);
    expect(cats.every((c) => c.color != 0), isTrue);
  });

  test('save computes stats and keeps every point', () async {
    final hike = (await repo.categories()).firstWhere((c) => c.name == 'Hike');
    final pts = walk(500, climbPerM: 0.1); // 500 m, +50 m
    final id = await repo.save(name: 'Parnitha', categoryId: hike.id, points: pts);
    final j = (await repo.journey(id))!;
    expect(j.name, 'Parnitha');
    expect(j.categoryId, hike.id);
    expect(j.distanceM, closeTo(500, 1));
    expect(j.durationS, 500);
    expect(j.gainM, closeTo(50, 4));
    expect(j.startedAt, pts.first.time);
    final back = await repo.points(id);
    expect(back.length, pts.length);
    expect(back.last.lat, closeTo(pts.last.lat, 1e-9));
    expect(back.last.altitudeM, closeTo(150, 1e-6));
  });

  test('list filters by category, searches by name, sorts', () async {
    final cats = await repo.categories();
    final run = cats.firstWhere((c) => c.name == 'Run').id;
    final hike = cats.firstWhere((c) => c.name == 'Hike').id;
    await repo.save(name: 'Morning run', categoryId: run, points: walk(300));
    await repo.save(
        name: 'Long hike', categoryId: hike, points: walk(2000, startSec: 9999));
    await repo.save(
        name: 'Short hike', categoryId: hike, points: walk(100, startSec: 99999));

    final hikes = await repo.list(categoryIds: {hike});
    expect(hikes.map((j) => j.name), ['Short hike', 'Long hike']); // newest first

    final search = await repo.list(query: 'HIKE');
    expect(search.length, 2);

    final byDist = await repo.list(sort: JourneySort.distance);
    expect(byDist.first.name, 'Long hike');
  });

  test('rename, change category, delete', () async {
    final cats = await repo.categories();
    final id = await repo.save(
        name: 'x', categoryId: cats.first.id, points: walk(50));
    await repo.rename(id, 'Beach walk');
    await repo.setCategory(id, cats[2].id);
    final j = (await repo.journey(id))!;
    expect(j.name, 'Beach walk');
    expect(j.categoryId, cats[2].id);
    await repo.delete(id);
    expect(await repo.journey(id), isNull);
    expect(await repo.points(id), isEmpty);
  });

  test('category colour can be changed and a category added', () async {
    final c = (await repo.categories()).first;
    await repo.setCategoryColor(c.id, 0xFF123456);
    expect((await repo.categories()).first.color, 0xFF123456);
    await repo.addCategory('Ski', 0xFF00AAFF);
    expect((await repo.categories()).last.name, 'Ski');
  });

  test('category can be renamed', () async {
    final c = (await repo.categories()).first;
    await repo.renameCategory(c.id, '  Trail run ');
    expect((await repo.categories()).first.name, 'Trail run');
  });

  test('deleting a category moves its journeys to another one', () async {
    final cats = await repo.categories();
    final ski = await repo.addCategory('Ski', 0xFF00AAFF);
    final id = await repo.save(name: 's', categoryId: ski, points: walk(100));
    expect(await repo.journeyCount(ski), 1);
    await repo.deleteCategory(ski, moveTo: cats.last.id);
    expect((await repo.categories()).any((c) => c.id == ski), isFalse);
    expect((await repo.journey(id))!.categoryId, cats.last.id);
  });

  test('the last category cannot be deleted', () async {
    final cats = await repo.categories();
    for (final c in cats.skip(1)) {
      await repo.deleteCategory(c.id, moveTo: cats.first.id);
    }
    expect(() => repo.deleteCategory(cats.first.id, moveTo: cats.first.id),
        throwsStateError);
  });

  test('bounding box stored for fast map culling', () async {
    final cats = await repo.categories();
    final id = await repo.save(
        name: 'b', categoryId: cats.first.id, points: walk(1000));
    final j = (await repo.journey(id))!;
    expect(j.minLat, closeTo(38, 1e-9));
    expect(j.maxLat, closeTo(38 + 1000 * m, 1e-9));
  });

  test('refuses to save fewer than 2 points', () async {
    final cats = await repo.categories();
    expect(
      () => repo.save(name: 'x', categoryId: cats.first.id, points: walk(0)),
      throwsArgumentError,
    );
  });

  test('going and returning parts are saved, and deleted with it', () async {
    final cat = (await repo.categories()).first.id;
    const legs = [
      RouteLeg(0, back: false),
      RouteLeg(40, back: true),
      RouteLeg(60, back: false),
    ];
    final id = await repo.save(
        name: 'Two peaks', categoryId: cat, points: walk(500), legs: legs);
    final plain =
        await repo.save(name: 'One way', categoryId: cat, points: walk(500));
    expect(await repo.legs(id), legs);
    expect(await repo.legs(plain), RouteLeg.single);
    await repo.delete(id);
    expect(await repo.legs(id), RouteLeg.single);
  });

  test('parts that were not recorded stay marked', () async {
    final id = await repo.save(name: 'g', categoryId: 1, points: [
      for (final (i, p) in walk(500).indexed) i == 50 ? p.afterGap() : p,
    ]);
    final p = await repo.points(id);
    expect([for (final (i, x) in p.indexed) if (x.gap) i], [50]);
    expect((await repo.journey(id))!.distanceM, closeTo(495, 1));
    expect(await repo.replaceTrail(id + 1, p, RouteLeg.single), isFalse);
  });

  test('remembers where the phone held the direction to the street', () async {
    final w = walk(200);
    final id = await repo.save(
        name: 'S', categoryId: 1, points: [w[0], w[1].onStreet(), ...w.skip(2)]);
    final back = await repo.points(id);
    expect([for (final (i, p) in back.indexed) if (p.street) i], [1]);
  });

  test('a version 3 database is copied and keeps everything', () async {
    final dir = Directory.systemTemp.createTempSync('bt_db3');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/journeys.db';
    var r = await JourneyRepo.open(path, factory: databaseFactoryFfi);
    final cat = (await r.categories()).first.id;
    final id = await r.save(
        name: 'Old', categoryId: cat, points: walk(500, climbPerM: 0.1));
    await r.setGroundElevation(id,
        const ElevationStats(gainM: 34, lossM: 13, maxM: 195, minM: 168));
    await r.close();
    final raw = await databaseFactoryFfi.openDatabase(path);
    await raw.execute('DROP TABLE legs');
    await raw.execute('ALTER TABLE points DROP COLUMN gap');
    await raw.execute('ALTER TABLE points DROP COLUMN street');
    await raw.setVersion(3);
    await raw.close();

    r = await JourneyRepo.open(path, factory: databaseFactoryFfi);
    final j = (await r.journey(id))!;
    expect((j.name, j.gainM, j.maxAltM), ('Old', 34, 195));
    expect((await r.points(id)).length, 101);
    expect(await r.legs(id), RouteLeg.single);
    expect(await r.withoutGround(), isEmpty);
    await r.close();
    expect(File('$path.v3.bak').existsSync(), isTrue);
  });

  test('opening a version 1 database refreshes altitude figures only',
      () async {
    final dir = Directory.systemTemp.createTempSync('bt_db');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/journeys.db';
    var r = await JourneyRepo.open(path, factory: databaseFactoryFfi);
    final cat = (await r.categories()).first.id;
    final id = await r.save(
        name: 'Old', categoryId: cat, points: walk(500, climbPerM: 0.1));
    await r.close();
    // Make it look like the old app wrote it, with wrong figures.
    final raw = await databaseFactoryFfi.openDatabase(path);
    await raw.update('journeys', {'gain_m': 216.0, 'max_alt_m': 275.0});
    await raw.execute('ALTER TABLE journeys DROP COLUMN ground');
    await raw.execute('DROP TABLE legs');
    await raw.execute('ALTER TABLE points DROP COLUMN gap');
    await raw.execute('ALTER TABLE points DROP COLUMN street');
    await raw.setVersion(1);
    await raw.close();

    r = await JourneyRepo.open(path, factory: databaseFactoryFfi);
    final j = (await r.journey(id))!;
    expect(j.gainM, closeTo(50, 4));
    expect(j.maxAltM, closeTo(150, 3));
    expect(j.name, 'Old');
    expect(j.distanceM, closeTo(500, 1));
    expect((await r.points(id)).length, 101);

    // The old file is kept, and still holds what it held.
    final old = await databaseFactoryFfi.openDatabase('$path.v1.bak');
    expect((await old.query('journeys')).single['gain_m'], 216.0);
    await old.close();

    // Ground heights are applied once per journey.
    expect(await r.withoutGround(), [id]);
    await r.setGroundElevation(id,
        const ElevationStats(gainM: 34, lossM: 13, maxM: 195, minM: 168));
    expect((await r.journey(id))!.gainM, 34);
    expect(await r.withoutGround(), isEmpty);
    await r.close();
  });
}
