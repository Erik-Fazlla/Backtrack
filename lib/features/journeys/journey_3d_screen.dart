import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app_services.dart';
import '../../core/drawn_once.dart';
import '../../core/route.dart';
import '../../services/app_settings.dart';
import '../../services/display_trail.dart';
import '../../services/journey_repo.dart';
import '../../services/map_files.dart';
import '../../services/offline_maps.dart';
import '../map/map_geometry.dart';
import '../map/mountain_style.dart';
import '../map/terrain_3d.dart';
import '../map/trail_view.dart';

/// One journey on a 3D landscape. One finger moves, two fingers turn, tilt
/// and zoom. Drawn from the offline map and height files.
class Journey3dScreen extends StatefulWidget {
  const Journey3dScreen({
    super.key,
    required this.services,
    required this.journey,
    required this.color,
  });
  final AppServices services;
  final Journey journey;
  final Color color;

  /// 3D needs both a map and a height file for the place.
  static bool available(AppServices s, Journey j) =>
      s.maps?.regionFor(j.minLat, j.minLon) != null &&
      s.maps?.terrainFor(j.minLat, j.minLon) != null;

  @override
  State<Journey3dScreen> createState() => _Journey3dScreenState();
}

class _Journey3dScreenState extends State<Journey3dScreen> {
  Journey get _j => widget.journey;
  OfflineMaps get _maps => widget.services.maps!;
  final _view = GlobalKey<Terrain3dState>();
  bool _ready = false;

  /// Real heights look flat on a phone; 1.5x reads as the hill you walked.
  bool _taller = true;

  Future<String?> _scene(MapFiles files) async {
    final repo = widget.services.repo;
    final (pts, legs) = await displayRoute(
        widget.services,
        await repo.points(widget.journey.id),
        await repo.legs(widget.journey.id));
    final dark = widget.services.settings?.mapStyle == MapStyle.dark;
    final layers = await mountainLayers3d(
        dark: dark, calm: widget.services.settings?.calmRoads ?? true);
    if (!mounted || pts.length < 2) return null;
    // The page runs under the phone's transparent navigation bar.
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    String hex(Color c) =>
        '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    return 'showJourney(${jsonEncode({
          'trail': [
            for (final p in pts) [p.lon, p.lat]
          ],
          'lines': routeGeoJson(
            drawnOnce(pts, legs),
            gaps: gapLines(pts),
            out: hex(hasWayBack(legs) ? TrailView.outColor : widget.color),
            back: hex(TrailView.backColor),
            width: 5.5,
          ),
          'layers': layers,
          'dark': dark,
          'mapMaxZoom': files.mapMaxZoom,
          'terrainMaxZoom': files.terrainMaxZoom,
          'height': _height,
          'bottom': bottom,
        })})';
  }

  double get _height => _taller ? 1.5 : 1.0;
  void _run(String js) => _view.currentState?.run(js);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.journey.name),
          actions: [
            IconButton(
              tooltip: 'Back to the first view',
              icon: const Icon(Icons.restart_alt),
              onPressed: _ready ? () => _run('resetView()') : null,
            ),
          ],
        ),
        body: Stack(
          children: [
            Positioned.fill(
              child: Terrain3d(
                key: _view,
                mapPath: _maps.regionFor(_j.minLat, _j.minLon)!.path,
                terrainPath: _maps.terrainFor(_j.minLat, _j.minLon)!.path,
                scene: _scene,
                onReady: () => setState(() => _ready = true),
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: FilterChip(
                label: const Text('Taller hills'),
                selected: _taller,
                onSelected: (on) {
                  setState(() => _taller = on);
                  if (_ready) _run('setHeight($_height)');
                },
              ),
            ),
          ],
        ),
      );
}
