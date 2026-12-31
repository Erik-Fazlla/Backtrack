import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_services.dart';
import '../../core/drawn_once.dart';
import '../../core/route.dart';
import '../../services/app_settings.dart';
import '../../services/display_trail.dart';
import '../../services/journey_repo.dart';
import '../../services/map_files.dart';
import '../map/map_geometry.dart';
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
  static const _channel = MethodChannel('backtrack/terrain3d');
  MapFiles? _files;
  bool _ready = false;
  String? _error;
  Timer? _slow;

  /// Real heights look flat on a phone; 1.5x reads as the hill you walked.
  bool _taller = true;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onCall);
    _open();
  }

  @override
  void dispose() {
    _slow?.cancel();
    _channel.setMethodCallHandler(null);
    _files?.close();
    super.dispose();
  }

  Future<void> _open() async {
    final j = widget.journey;
    final maps = widget.services.maps!;
    try {
      final files = await MapFiles.open(
        mapPath: maps.regionFor(j.minLat, j.minLon)!.path,
        terrainPath: maps.terrainFor(j.minLat, j.minLon)!.path,
        asset: (p) async =>
            Uint8List.sublistView(await rootBundle.load(p)),
      );
      if (!mounted) return files.close();
      setState(() => _files = files);
      _slow = Timer(const Duration(seconds: 25), () {
        if (mounted && !_ready) {
          setState(() => _error = 'The 3D view did not start on this phone.');
        }
      });
    } catch (e) {
      debugPrint('[3d] $e');
      if (mounted) setState(() => _error = 'Could not open the map files.');
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'file':
        final r = await _files?.read(call.arguments as String);
        return r == null
            ? null
            : {
                'status': r.status,
                'type': r.type,
                'bytes': Uint8List.fromList(r.bytes),
              };
      case 'message':
        final m = jsonDecode(call.arguments as String) as Map;
        if (m['loaded'] == true) await _show();
        if (m['ready'] == true && mounted) {
          setState(() {
            _ready = true;
            _error = null;
          });
        }
        if (m['error'] != null) debugPrint('[3d] ${m['error']}');
    }
    return null;
  }

  Future<void> _show() async {
    final files = _files;
    final repo = widget.services.repo;
    final (pts, legs) = await displayRoute(
        widget.services,
        await repo.points(widget.journey.id),
        await repo.legs(widget.journey.id));
    if (!mounted || files == null || pts.length < 2) return;
    // The page runs under the phone's transparent navigation bar.
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    String hex(Color c) =>
        '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    await _run('showJourney(${jsonEncode({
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
          'dark': widget.services.settings?.mapStyle == MapStyle.dark,
          'mapMaxZoom': files.mapMaxZoom,
          'terrainMaxZoom': files.terrainMaxZoom,
          'height': _height,
          'bottom': bottom,
        })})');
  }

  double get _height => _taller ? 1.5 : 1.0;
  Future<void> _run(String js) => _channel.invokeMethod('run', js);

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
            if (_files != null)
              AndroidView(
                viewType: 'backtrack/terrain3d',
                gestureRecognizers: {
                  Factory<OneSequenceGestureRecognizer>(
                      EagerGestureRecognizer.new),
                },
              ),
            if (_error != null)
              Center(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_error!),
                  ),
                ),
              )
            else if (!_ready)
              const Center(child: CircularProgressIndicator()),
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
