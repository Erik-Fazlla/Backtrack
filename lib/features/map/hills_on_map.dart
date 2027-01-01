import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../services/app_settings.dart';
import '../../services/hill_lines.dart';
import '../../services/offline_maps.dart';
import 'mountain_style.dart';

/// Which map a screen shows, and how.
typedef MapLook = ({String? map, String? heights, bool dark, bool calm});

/// The mountain map for one native map: its style, and height lines for the
/// part on screen. Extra to the map: whatever fails here, the map, the trail
/// and your position stay.
class HillsOnMap {
  HillLines? _lines;
  MapLibreMapController? _map;
  Set<HillTile> _shown = const {};
  int _round = 0;
  Timer? _later;
  DateTime _last = DateTime(0);
  bool _closed = false;

  static MapLook lookFor(OfflineMaps? maps, AppSettings? settings) {
    final map = maps?.active;
    final ground = map == null
        ? null
        : maps!.terrainFor(
            (map.minLat + map.maxLat) / 2, (map.minLon + map.maxLon) / 2);
    return (
      map: map?.path,
      heights: ground?.path,
      dark: settings?.mapStyle == MapStyle.dark,
      calm: settings?.calmRoads ?? true,
    );
  }

  /// The style for [look], or null if [wanted] says it is no longer needed.
  Future<String?> restyle(MapLook look, bool Function() wanted) async {
    final (map: path, :heights, :dark, :calm) = look;
    HillLines? lines;
    if (path != null && heights != null) {
      try {
        lines = await HillLines.open(heights);
      } catch (e) {
        debugPrint('[hills] $e');
      }
    }
    final style = await mountainStyle(
        mapPath: path,
        terrainPath: lines == null ? null : heights,
        dark: dark,
        calm: calm);
    if (_closed || !wanted()) {
      await lines?.close();
      return null;
    }
    final old = _lines;
    _lines = lines;
    _map = null;
    await old?.close();
    return style;
  }

  /// The style is on [map] now, still without lines.
  void ready(MapLibreMapController map) {
    _map = map;
    _shown = const {};
    _last = DateTime(0);
    moved();
  }

  /// The map came to rest. While it follows you that is many times a second,
  /// so look at most once a second.
  void moved() {
    if (_closed || _lines == null || _map == null) return;
    if (_later?.isActive ?? false) return;
    final wait = const Duration(seconds: 1) - DateTime.now().difference(_last);
    _later = Timer(wait.isNegative ? Duration.zero : wait, () {
      _last = DateTime.now();
      unawaited(_draw());
    });
  }

  Future<void> _draw() async {
    final map = _map, lines = _lines;
    if (_closed || map == null || lines == null) return;
    final mine = ++_round;
    try {
      final zoom = map.cameraPosition?.zoom ?? 0;
      final b = await map.getVisibleRegion();
      final south = b.southwest.latitude, north = b.northeast.latitude;
      final west = b.southwest.longitude, east = b.northeast.longitude;
      // Not from far: they would only be a blur.
      List<HillTile> around(double part) => zoom < 10.3
          ? const []
          : HillLines.cover(
              south - (north - south) * part,
              west - (east - west) * part,
              north + (north - south) * part,
              east + (east - west) * part,
              (zoom + 0.3).floor());
      if (_shown.isNotEmpty && _shown.containsAll(around(0))) return;
      final tiles = around(0.25);
      if (tiles.isEmpty && _shown.isEmpty) return;
      final clock = Stopwatch()..start();
      final data = await lines.geoJson(tiles);
      if (_closed || mine != _round || map != _map || lines != _lines) return;
      await map.setGeoJsonSource(hillLinesSource, data);
      _shown = tiles.toSet();
      debugPrint(
          '[hills] ${tiles.length} tiles in ${clock.elapsedMilliseconds} ms');
    } catch (e) {
      debugPrint('[hills] $e');
    }
  }

  void dispose() {
    _closed = true;
    _later?.cancel();
    _map = null;
    _lines?.close();
  }
}
