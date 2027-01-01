import 'dart:io';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/services/map_files.dart';
import 'package:backtrack/services/offline_maps.dart';
import 'package:backtrack/services/terrain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmtiles/pmtiles.dart' show ZXY;

/// Uses the real files in maps/ (not in git); skipped where they are missing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const map = 'maps/greece.pmtiles', heights = 'maps/greece-terrain.pmtiles';
  final skip = File(map).existsSync() && File(heights).existsSync()
      ? false
      : 'needs the Greece map and height files';

  test('3D view files: tiles, scripts, and nothing outside', () async {
    final f = await MapFiles.open(
        mapPath: map,
        terrainPath: heights,
        asset: (p) => File(p).readAsBytes(),
        hillLines: (z, x, y) async =>
            z == 13 ? [1, 2, 3] : throw StateError('broken'));
    addTearDown(f.close);
    // Height lines: made on request; a failure is a map without them.
    expect((await f.read('/hills/13/1/1')).bytes, [1, 2, 3]);
    final none = await f.read('/hills/12/1/1');
    expect(none.status, 200);
    expect(none.bytes, isEmpty);
    final page = await f.read('/map3d/index.html');
    expect((page.status, page.type), (200, 'text/html'));
    expect((await f.read('/map3d/maplibre-gl-worker.mjs')).status, 200);
    expect((await f.read('/style/light.json')).status, 200);
    expect((await f.read('/style/fonts/Roboto/768-1023.pbf')).bytes,
        isNotEmpty);

    // Mount Parnitha.
    final h = await f.read('/terrain/11/1158/788');
    expect((h.status, h.type), (200, 'image/webp'));
    expect((await f.read('/map/11/1158/788')).bytes, isNotEmpty);

    // London is not in the Greece files.
    expect((await f.read('/terrain/11/1023/681')).status, 404);
    expect((await f.read('/map/11/1023/681')).bytes, isEmpty);
    for (final bad in ['/', '/map3d/../map/light.json', '/etc/passwd',
        '/map/99/1/1', '/style/none.json']) {
      expect((await f.read(bad)).bytes, isEmpty, reason: bad);
    }
    expect(const ZXY(11, 1158, 788).toTileId(), greaterThan(0));
  }, skip: skip);

  test('ground heights match known places', () async {
    final t = await Terrain.open(heights);
    addTearDown(t.close);
    expect(await t.heightAt(37.7, 23.6), closeTo(0, 2)); // Saronic Gulf
    expect(await t.heightAt(38.1737, 23.7175), closeTo(1390, 25)); // Parnitha
    expect(await t.heightAt(51.5, -0.12), isNull); // London
    final h = await t.heights([
      TrackPoint(
          lat: 37.9819, lon: 23.7431, accuracyM: 5, time: DateTime.utc(2026)),
    ]);
    expect(h.single, closeTo(265, 15)); // Lycabettus
  }, skip: skip);

  test('a height file is not offered as a map', () async {
    final m = OfflineMaps(Directory('maps'));
    await m.scan();
    expect(m.regions.map((r) => r.name), contains('greece'));
    expect(m.regions.map((r) => r.name), isNot(contains('greece-terrain')));
    expect(m.terrainFor(38, 23.7)?.name, 'greece-terrain');
    expect(m.terrainFor(51.5, 0), isNull);
  }, skip: skip);
}
