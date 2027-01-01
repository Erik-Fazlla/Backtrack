import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/geo.dart';
import '../../core/route.dart';
import '../../services/app_settings.dart';
import '../../services/heading_service.dart';
import '../../services/offline_maps.dart';
import '../map/map_compass.dart';
import '../map/map_geometry.dart';
import '../map/trail_view.dart';

/// Real map with the trail drawn on top.
///
/// Map: an offline region file (.pmtiles, OpenStreetMap data) when one is
/// downloaded — works with no signal at all. Without one, falls back to
/// online OpenStreetMap tiles. The trail, start and "you are here" are
/// drawn by us, so they always show even when no map loads.
class TrailMap extends StatefulWidget {
  const TrailMap({
    super.key,
    required this.points,
    required this.current,
    required this.recording,
    this.showTiles = true,
    this.maps,
    this.settings,
    this.heading,
    this.controlsTop = 12,
    this.controlsBottom = 12,
    this.legs = RouteLeg.single,
  });

  /// Going and returning parts of [points].
  final List<RouteLeg> legs;

  /// Compass sensor: orange beam on the dot, turn-with-me.
  final HeadingService? heading;

  /// Space to keep clear for overlays (full-screen mode).
  final double controlsTop;
  final double controlsBottom;

  final OfflineMaps? maps;
  final AppSettings? settings;

  final List<TrackPoint> points;
  final TrackPoint? current;
  final bool recording;

  /// False in widget tests (no network).
  final bool showTiles;

  @override
  State<TrailMap> createState() => _TrailMapState();
}

class _TrailMapState extends State<TrailMap>
    with SingleTickerProviderStateMixin {
  final _map = TrailViewController();

  // Smooth motion: GPS gives one fix per second. Between fixes we move the
  // dot along the GPS heading at the GPS speed (display only, never saved),
  // so it glides instead of jumping 1-2 m every second.
  late final Ticker _ticker = createTicker(_onTick);
  TrackPoint? _shownFix;
  DateTime _fixArrivedAt = DateTime.now();
  TrackPoint? _display;
  Duration _lastFrame = Duration.zero;

  void _onTick(Duration elapsed) {
    if (elapsed - _lastFrame < const Duration(milliseconds: 50)) return;
    _lastFrame = elapsed;
    final fix = widget.current;
    if (fix == null || !widget.recording) return;
    final d = extrapolate(fix, DateTime.now().difference(_fixArrivedAt));
    if (_display != null &&
        d.lat == _display!.lat &&
        d.lon == _display!.lon) {
      return; // standing still: no repaint
    }
    setState(() => _display = d);
    if (_follow) _map.move(d);
  }

  void _syncTicker() {
    if (widget.recording && !_ticker.isActive) {
      _ticker.start();
    } else if (!widget.recording && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void initState() {
    super.initState();
    _shownFix = widget.current;
    _display = widget.current;
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _map.dispose();
    super.dispose();
  }

  /// True while the camera follows the blue dot. Turns off when the
  /// user pans; the "locate" button turns it back on.
  bool _follow = true;

  @override
  void didUpdateWidget(TrailMap old) {
    super.didUpdateWidget(old);
    if (!identical(widget.current, _shownFix)) {
      _shownFix = widget.current;
      _fixArrivedAt = DateTime.now();
      _display = widget.current;
    }
    _syncTicker();
    if (old.recording && !widget.recording) {
      _follow = false;
      _map.fit(widget.points, maxZoom: 17, animate: true);
      return;
    }
    if (!old.recording && widget.recording) _follow = true;
    if (widget.recording && _follow && _display != null) _closeTo(_display!);
  }

  void _fitTrail() {
    setState(() => _follow = false);
    _map.fit(widget.points, maxZoom: 17, animate: true);
  }

  /// Where the map opens: a finished trail whole, else you, else Athens.
  MapView _initial(Size size) {
    final pts = widget.points;
    if (!widget.recording && pts.length > 1) {
      return fitView(pts, width: size.width, height: size.height);
    }
    final at = widget.current ?? pts.firstOrNull;
    return at == null
        ? (lat: 37.9838, lon: 23.7275, zoom: 11, bearing: 0)
        : (lat: at.lat, lon: at.lon, zoom: 16, bearing: 0);
  }

  /// Centre on [p], close enough to see the streets or paths around it.
  void _closeTo(TrackPoint p, {bool animate = false}) {
    final z = _map.zoom ?? 16;
    _map.move(p, zoom: z < 15 ? 16 : z, animate: animate);
  }

  /// Back to you, however far the map was moved or zoomed. With no position
  /// (location off): the end of the trail, else where the map opened.
  void _backToMe() {
    setState(() => _follow = true);
    final p = widget.current ?? widget.points.lastOrNull;
    if (p == null) {
      _map.reopen();
    } else {
      // While recording the next step moves the map anyway.
      _closeTo(p, animate: !widget.recording);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.recording ? (_display ?? widget.current) : widget.current;
    return Stack(
      children: [
        Positioned.fill(
          child: TrailView(
            controller: _map,
            points: widget.points,
            legs: widget.legs,
            color: TrailView.outColor,
            maps: widget.maps,
            settings: widget.settings,
            showTiles: widget.showTiles,
            initial: _initial,
            live: widget.recording,
            me: me,
            showAccuracy: widget.recording,
            heading: widget.heading,
            startPin: TrailPin.start,
            creditBottom: widget.controlsBottom,
            onUserMove: () {
              if (_follow) setState(() => _follow = false);
            },
          ),
        ),
        Positioned(
          right: 12,
          top: widget.controlsTop,
          child: MapCompass(
            map: _map,
            heading: widget.heading,
            turnWithMeEnabled: widget.settings?.turnWithMe ?? false,
          ),
        ),
        Positioned(
          right: 12,
          bottom: widget.controlsBottom,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.recording && widget.points.length > 1)
                FloatingActionButton.small(
                  heroTag: 'fit_trail',
                  onPressed: _fitTrail,
                  tooltip: 'Show whole trail',
                  child: const Icon(Icons.fit_screen),
                ),
              const SizedBox(height: 8),
              FloatingActionButton.small(
                heroTag: 'locate',
                onPressed: _backToMe,
                tooltip: 'Back to me',
                child: Icon(
                    _follow ? Icons.my_location : Icons.location_searching),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
