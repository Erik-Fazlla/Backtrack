import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/angles.dart';
import '../../core/drawn_once.dart';
import '../../core/geo.dart';
import '../../core/route.dart';
import '../../services/app_settings.dart';
import '../../services/heading_service.dart';
import '../../services/offline_maps.dart';
import 'engine_style.dart';
import 'heading_beam.dart';
import 'hills_on_map.dart';
import 'map_geometry.dart';

/// Moves a [TrailView]. Calls made before the map exists set where it opens.
class TrailViewController {
  MapLibreMapController? _map;
  Size _size = Size.zero;
  MapView? _wanted;
  MapView? _opened;

  /// Until then the camera is still on its way to [_wanted], so the next
  /// call must build on [_wanted], not on where the camera is now.
  DateTime _arrives = DateTime(0);

  /// Compass direction at the top of the map, degrees.
  final bearing = ValueNotifier<double>(0);

  /// Fires when the user twists the map by hand.
  final twisted = ChangeSignal();

  /// Fingers on the map now.
  int _fingers = 0;
  bool get twisting => _fingers > 1;

  double? get zoom => _now?.zoom;

  /// Where the map is, or is about to be. Fingers on the map overrule us.
  MapView? get _now {
    final at = _map?.cameraPosition;
    if (at == null || (_fingers == 0 && DateTime.now().isBefore(_arrives))) {
      return _wanted;
    }
    return (
      lat: at.target.latitude,
      lon: at.target.longitude,
      zoom: at.zoom,
      bearing: at.bearing,
    );
  }

  void _go(MapView v, {bool animate = false}) {
    _wanted = v;
    _arrives =
        DateTime.now().add(Duration(milliseconds: animate ? 450 : 150));
    final map = _map;
    if (map == null) {
      bearing.value = v.bearing;
      return;
    }
    final update = CameraUpdate.newCameraPosition(_position(v));
    unawaited(_quiet(() => animate
        ? map.animateCamera(update, duration: const Duration(milliseconds: 400))
        : map.moveCamera(update)));
  }

  MapView _open(MapView Function() initial) {
    _opened ??= initial();
    return _wanted ??= _opened!;
  }

  static CameraPosition _position(MapView v) => CameraPosition(
      target: LatLng(v.lat, v.lon), zoom: v.zoom, bearing: v.bearing);

  void move(TrackPoint to, {double? zoom, bool animate = false}) => _go((
        lat: to.lat,
        lon: to.lon,
        zoom: zoom ?? this.zoom ?? 16,
        bearing: _now?.bearing ?? bearing.value,
      ), animate: animate);

  /// Turn the map so [degrees] is up.
  void rotate(double degrees, {bool animate = false}) {
    final at = _now;
    if (at == null) {
      bearing.value = degrees;
      return;
    }
    _go((lat: at.lat, lon: at.lon, zoom: at.zoom, bearing: degrees),
        animate: animate);
  }

  void fit(List<TrackPoint> points,
      {double padding = 48, double maxZoom = 18, bool animate = false}) {
    if (points.isEmpty || _size.isEmpty) return;
    _go(
        fitView(points,
            width: _size.width,
            height: _size.height,
            padding: padding,
            maxZoom: maxZoom,
            bearing: _now?.bearing ?? bearing.value),
        animate: animate);
  }

  /// Back to where the map opened.
  void reopen() {
    if (_opened case final v?) _go(v, animate: true);
  }

  void _onCamera(CameraPosition p) {
    if (_map == null) return; // late event from a closed map
    final before = bearing.value;
    if ((p.bearing - before).abs() < 0.5) return;
    bearing.value = p.bearing;
    if (twisting) twisted.fire();
  }

  void dispose() {
    _map = null;
    bearing.dispose();
    twisted.dispose();
  }
}

/// A [ChangeNotifier] others can fire.
class ChangeSignal extends ChangeNotifier {
  void fire() => notifyListeners();
}

/// The map may be closing or changing style; the next update repairs it.
Future<void> _quiet<T>(Future<T> Function() call) async {
  try {
    await call();
  } on PlatformException catch (e) {
    debugPrint('[map] ${e.code} ${e.message}');
  } on MissingPluginException catch (e) {
    debugPrint('[map] $e');
  }
}

/// Start / end marker.
enum TrailPin {
  /// Plain dot, while recording.
  start(Color(0xFF2E9E4F), null),
  flag(Color(0xFF2E9E4F), Icons.flag),
  finish(Color(0xFF34495E), Icons.sports_score);

  const TrailPin(this.color, this.icon);
  final Color color;
  final IconData? icon;
}

/// Native map with one trail on it, its pins, and "you are here" with the
/// compass beam. Shared by Record, Follow and journey details.
///
/// Map: the offline region file when there is one (works with no signal),
/// else online OpenStreetMap tiles.
class TrailView extends StatefulWidget {
  const TrailView({
    super.key,
    required this.controller,
    required this.points,
    required this.color,
    required this.maps,
    required this.settings,
    required this.showTiles,
    required this.initial,
    this.legs = RouteLeg.single,
    this.endAt,
    this.lineWidth = 5,
    this.live = false,
    this.me,
    this.showAccuracy = false,
    this.stepsBack = const [],
    this.heading,
    this.startPin = TrailPin.flag,
    this.endPin,
    this.canRotate = true,
    this.onUserMove,
    this.creditBottom = 12,
  });

  final TrailViewController controller;
  final List<TrackPoint> points;

  /// Going and returning parts of [points].
  final List<RouteLeg> legs;

  /// Colour of the going parts.
  final Color color;
  final double lineWidth;

  /// Still recording: the line keeps up with [me] between saved points.
  final bool live;
  final TrackPoint? me;
  final bool showAccuracy;

  /// Dashed line: the way back to the trail, as you came.
  final List<TrackPoint> stepsBack;
  final HeadingService? heading;
  final TrailPin startPin;
  final TrailPin? endPin;

  /// Where [endPin] stands; the last point when null.
  final TrackPoint? endAt;
  final OfflineMaps? maps;
  final AppSettings? settings;

  /// False in widget tests: they have no native map.
  final bool showTiles;

  /// Where the map opens, unless the controller was told something else.
  final MapView Function(Size size) initial;
  final bool canRotate;

  /// The user dragged or pinched the map.
  final VoidCallback? onUserMove;

  /// How far up the map credit (i) sits, to stay clear of panels.
  final double creditBottom;

  static const meColor = Color(0xFF1E6FE8);

  /// Journeys with a way back: blue, and green for new ways on the way back.
  static const outColor = Color(0xFF1E6FE8);
  static const backColor = Color(0xFF1FA84A);

  @override
  State<TrailView> createState() => _TrailViewState();
}

class _TrailViewState extends State<TrailView> {
  static const _trail = 'trail', _tail = 'tail', _pins = 'pins', _me = 'me';
  static const _accuracy = 'accuracy', _steps = 'steps';
  static const _empty = {
    'type': 'FeatureCollection',
    'features': <Map<String, dynamic>>[],
  };

  TrailViewController get _c => widget.controller;
  MapLook? _styleOf;
  final _hills = HillsOnMap();
  String? _style;
  int _styleLoads = 0;
  bool _ready = false;

  bool _sending = false, _again = false;

  /// What each source holds now. A new style starts with a new, empty map.
  var _sent = <String, Object?>{};
  double? _beamDrawn;

  final _downAt = <int, Offset>{};
  bool _moved = false;

  @override
  void initState() {
    super.initState();
    widget.maps?.addListener(_restyle);
    widget.settings?.addListener(_restyle);
    widget.heading?.addListener(_sync);
    _restyle();
  }

  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    _visible = visible;
    if (visible) _sync();
  }

  @override
  void didUpdateWidget(TrailView old) {
    super.didUpdateWidget(old);
    if (old.maps != widget.maps) {
      old.maps?.removeListener(_restyle);
      widget.maps?.addListener(_restyle);
    }
    if (old.settings != widget.settings) {
      old.settings?.removeListener(_restyle);
      widget.settings?.addListener(_restyle);
    }
    if (old.heading != widget.heading) {
      old.heading?.removeListener(_sync);
      widget.heading?.addListener(_sync);
    }
    _restyle();
    _sync();
  }

  @override
  void dispose() {
    widget.maps?.removeListener(_restyle);
    widget.settings?.removeListener(_restyle);
    widget.heading?.removeListener(_sync);
    _hills.dispose();
    _ready = false;
    _c._map = null;
    _c._fingers = 0;
    super.dispose();
  }

  Future<void> _restyle() async {
    if (!widget.showTiles) return;
    final want = HillsOnMap.lookFor(widget.maps,
        dark: widget.settings?.mapStyle == MapStyle.dark);
    if (want == _styleOf) return;
    _styleOf = want;
    final style = await _hills.restyle(want, () => mounted && want == _styleOf);
    if (style == null || !mounted) return;
    setState(() {
      _style = style;
      _ready = false;
    });
  }

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Future<void> _onStyleLoaded() async {
    final map = _c._map;
    if (map == null) return;
    final mine = ++_styleLoads;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    _ready = false;
    await _quiet<void>(() async {
      for (final s in [_accuracy, _trail, _tail, _steps, _pins, _me]) {
        await map.addGeoJsonSource(s, _empty);
      }
      final me = _hex(TrailView.meColor);
      await map.addFillLayer(_accuracy, 'accuracy-fill',
          FillLayerProperties(fillColor: me, fillOpacity: 0.15),
          enableInteraction: false);
      await map.addLineLayer(_accuracy, 'accuracy-edge',
          LineLayerProperties(lineColor: me, lineOpacity: 0.4, lineWidth: 1),
          enableInteraction: false);
      // White edges first, so the live end never cuts across the line.
      for (final edge in [true, false]) {
        for (final s in [_trail, _tail]) {
          await map.addLineLayer(
              s,
              '$s-${edge ? 'edge' : 'line'}',
              LineLayerProperties(
                lineColor: edge ? '#FFFFFF' : ['get', 'color'],
                lineWidth: ['get', edge ? 'edge' : 'width'],
                lineCap: 'round',
                lineJoin: 'round',
              ),
              filter: edge ? null : ['!', ['has', 'gap']],
              enableInteraction: false);
        }
      }
      for (final s in [_trail, _tail]) {
        await map.addLineLayer(
            s,
            '$s-gap',
            const LineLayerProperties(
              lineColor: ['get', 'color'],
              lineWidth: ['get', 'width'],
              lineDasharray: [1.5, 1.5],
            ),
            filter: ['has', 'gap'],
            enableInteraction: false);
      }
      await map.addLineLayer(
          _steps,
          'steps-line',
          LineLayerProperties(
            lineColor: me,
            lineWidth: 4,
            lineDasharray: [1, 1.5],
          ),
          enableInteraction: false);
      for (final p in TrailPin.values) {
        if (p.icon case final icon?) {
          await map.addImage('pin-${p.name}', await _iconImage(icon, ratio),
              false, ratio);
        }
      }
      _beamDrawn = null;
      await _drawBeam(map, ratio);
      await map.addSymbolLayer(
          _me,
          'me-beam',
          const SymbolLayerProperties(
            iconImage: 'beam',
            iconRotate: ['get', 'heading'],
            iconRotationAlignment: 'map',
            iconAllowOverlap: true,
            iconIgnorePlacement: true,
          ),
          filter: ['has', 'heading'],
          enableInteraction: false);
      await map.addCircleLayer(
          _pins,
          'pins-dot',
          const CircleLayerProperties(
            circleColor: ['get', 'color'],
            circleRadius: ['get', 'radius'],
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 3,
          ),
          enableInteraction: false);
      await map.addSymbolLayer(
          _pins,
          'pins-icon',
          const SymbolLayerProperties(
            iconImage: ['get', 'icon'],
            iconAllowOverlap: true,
            iconIgnorePlacement: true,
          ),
          filter: ['has', 'icon'],
          enableInteraction: false);
      await map.addCircleLayer(
          _me,
          'me-dot',
          CircleLayerProperties(
            circleColor: me,
            circleRadius: 8,
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 3,
          ),
          enableInteraction: false);
    });
    if (!mounted || mine != _styleLoads) return;
    _sent = {};
    _ready = true;
    await _sync();
    // After the trail: that is what must be there first.
    if (mounted && map == _c._map) _hills.ready(map);
  }

  static Future<Uint8List> _image(
      double side, double ratio, void Function(Canvas, Size) paint) async {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(ratio);
    paint(canvas, Size.square(side));
    final px = (side * ratio).round();
    final picture = rec.endRecording();
    final image = await picture.toImage(px, px);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  }

  static Future<Uint8List> _iconImage(IconData icon, double ratio) =>
      _image(14, ratio, (canvas, _) {
        TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(
              fontSize: 14,
              height: 1,
              color: Colors.white,
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
            ),
          ),
        )
          ..layout()
          ..paint(canvas, Offset.zero);
      });

  /// The beam is wider when the compass is less sure. Steps of 10 degrees.
  Future<void> _drawBeam(MapLibreMapController map, double ratio) async {
    final width =
        (beamWidthDeg(widget.heading?.accuracyDeg) / 10).round() * 10.0;
    if (width == _beamDrawn) return;
    _beamDrawn = width;
    await map.addImage(
        'beam',
        await _image(140, ratio, (c, s) => paintHeadingBeam(c, s, width)),
        false,
        ratio);
  }

  /// Send what changed. One round at a time; changes meanwhile make one more.
  Future<void> _sync() async {
    // Covered by another screen: drawing it would only slow that one down.
    if (!_visible) return;
    if (_sending) {
      _again = true;
      return;
    }
    _sending = true;
    try {
      do {
        _again = false;
        final map = _c._map;
        if (!mounted || !_ready || map == null) return;
        await _quiet(() => _send(map));
      } while (_again);
    } finally {
      _sending = false;
    }
  }

  Future<void> _send(MapLibreMapController map) async {
    final w = widget;
    final pts = w.points, me = w.me;
    final ratio = MediaQuery.devicePixelRatioOf(context);

    final sent = _sent;
    Future<void> put(
        String source, Object? key, Map<String, dynamic> Function() data) async {
      if (sent.containsKey(source) && sent[source] == key) return;
      await map.setGeoJsonSource(source, data());
      sent[source] = key;
    }

    final settled = w.live ? settledCount(pts.length) : pts.length;
    final lines = drawnOnce(pts, w.legs);
    final fixed = [for (final l in lines) ?_part(l, 0, settled)];
    await put(
        _trail,
        (
          w.live ? (settled, settled == 0 ? null : pts.first) : (pts, settled),
          // Turning round takes back a little of what was drawn already.
          Object.hashAll([
            for (final l in fixed) ...[l.back, l.points.length, l.at.last],
          ]),
          w.color,
        ),
        () => _lines(w, fixed, gapLines(pts.sublist(0, settled))));
    await put(
        _tail,
        w.live ? (pts.length, pts.firstOrNull, me, w.legs.last) : null,
        () => _tailGeoJson(w, lines, settled));

    final end = w.endPin;
    final last = end == null ? null : w.endAt ?? pts.lastOrNull;
    await put(
        _pins,
        (pts.firstOrNull, last, w.startPin, end),
        () => featureCollection([
              if (pts.isNotEmpty) _pin(pts.first, w.startPin),
              if (last != null) _pin(last, end!),
            ]));

    final steps = w.stepsBack;
    await put(
        _steps,
        (steps.length, steps.lastOrNull),
        () => featureCollection([
              if (steps.length > 1) lineFeature(steps),
            ]));

    final sure = w.showAccuracy ? me : null;
    await put(_accuracy, sure, () => accuracyGeoJson(sure));

    final heading = w.heading?.trustedHeading;
    if (heading != null) await _drawBeam(map, ratio);
    await put(
        _me,
        (me, heading),
        () => featureCollection([
              if (me != null) pointFeature(me, {'heading': ?heading}),
            ]));
  }

  /// The part of [l] that comes with points [from] up to [to].
  static DrawnLine? _part(DrawnLine l, int from, int to) {
    final a = l.at.indexWhere((i) => i >= from);
    final b = l.at.lastIndexWhere((i) => i < to);
    if (a < 0 || b <= a) return null;
    return DrawnLine(l.points.sublist(a, b + 1), l.at.sublist(a, b + 1),
        back: l.back);
  }

  static Map<String, dynamic> _lines(
          TrailView w, List<DrawnLine> lines, List<List<TrackPoint>> gaps) =>
      routeGeoJson(lines,
          gaps: gaps,
          out: _hex(w.color),
          back: _hex(TrailView.backColor),
          width: w.lineWidth);

  /// The growing end of the line, up to where you are. Nothing grows while
  /// you walk a way that is already drawn.
  static Map<String, dynamic> _tailGeoJson(
      TrailView w, List<DrawnLine> lines, int settled) {
    final pts = w.points, me = w.me;
    if (!w.live || pts.isEmpty) return featureCollection(const []);
    final from = math.max(0, settled - 1);
    final growing = [for (final l in lines) ?_part(l, from, pts.length)];
    if (me != null) {
      final last = lines.lastOrNull;
      if (pts.length == 1 || pts.last.gap) {
        growing.add(DrawnLine([pts.last, me], const [0, 0],
            back: w.legs.last.back));
      } else if (last != null && identical(last.points.last, pts.last)) {
        growing.add(
            DrawnLine([pts.last, me], const [0, 0], back: last.back));
      }
    }
    return _lines(w, growing, gapLines(pts.sublist(from)));
  }

  static Map<String, dynamic> _pin(TrackPoint p, TrailPin pin) =>
      pointFeature(p, {
        'color': _hex(pin.color),
        'radius': pin.icon == null ? 8 : 10,
        if (pin.icon != null) 'icon': 'pin-${pin.name}',
      });

  void _onDown(PointerDownEvent e) {
    if (_downAt.isEmpty) _moved = false;
    _downAt[e.pointer] = e.localPosition;
    _c._fingers = _downAt.length;
  }

  void _onMove(PointerMoveEvent e) {
    final from = _downAt[e.pointer];
    if (_moved || from == null) return;
    if ((e.localPosition - from).distance < kTouchSlop) return;
    _moved = true;
    widget.onUserMove?.call();
  }

  void _onUp(PointerEvent e) {
    _downAt.remove(e.pointer);
    _c._fingers = _downAt.length;
  }

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).colorScheme.surfaceContainerLow;
    return LayoutBuilder(builder: (context, box) {
      _c._size = box.biggest;
      final style = _style;
      return Listener(
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onUp,
        child: ColoredBox(
          color: background,
          child: style == null
              ? const SizedBox.expand()
              : MapLibreMap(
                  styleString: style,
                  initialCameraPosition: TrailViewController._position(
                      _c._open(() => widget.initial(box.biggest))),
                  minMaxZoomPreference:
                      const MinMaxZoomPreference(minMapZoom, maxMapZoom),
                  trackCameraPosition: true,
                  tiltGesturesEnabled: false,
                  rotateGesturesEnabled: widget.canRotate,
                  compassEnabled: false,
                  annotationOrder: const [],
                  foregroundLoadColor: background,
                  attributionButtonPosition:
                      AttributionButtonPosition.bottomLeft,
                  attributionButtonMargins: math.Point(12, widget.creditBottom),
                  // The map wins drags over a scrolling page around it.
                  gestureRecognizers: {
                    Factory<OneSequenceGestureRecognizer>(
                        EagerGestureRecognizer.new),
                  },
                  onMapCreated: (c) {
                    _c._map = c;
                    // Asked to move while the map was being created.
                    if (_c._wanted case final v?) _c._go(v);
                  },
                  onCameraMove: _c._onCamera,
                  onCameraIdle: () {
                    if (_visible) _hills.moved();
                  },
                  onStyleLoadedCallback: _onStyleLoaded,
                ),
        ),
      );
    });
  }
}
