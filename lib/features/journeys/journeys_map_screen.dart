import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../app_services.dart';
import '../../core/drawn_once.dart';
import '../../core/route.dart';
import '../../services/app_settings.dart';
import '../../services/journey_repo.dart';
import '../../services/map_files.dart';
import '../map/engine_style.dart' show maxMapZoom, minMapZoom;
import '../map/hills_on_map.dart';
import '../map/mountain_style.dart';
import '../map/terrain_3d.dart';
import 'format.dart';
import 'journey_detail_screen.dart';
import 'journey_numbers.dart';
import 'journey_picker.dart';

/// Every saved journey drawn on one map in its category colour.
/// Tap a line to highlight that journey; the others fade.
class JourneysMapScreen extends StatefulWidget {
  const JourneysMapScreen({super.key, required this.services});
  final AppServices services;

  @override
  State<JourneysMapScreen> createState() => JourneysMapScreenState();
}

class _Track {
  _Track(this.journey, this.parts);
  final Journey journey;

  /// The trail, every way once, cut where it was not recorded.
  final List<List<LatLng>> parts;
  late final points = [for (final p in parts) ...p];
}

/// The files the landscape is drawn from, and where it is being looked at.
class _Land {
  _Land(this.map, this.ground);
  final String map, ground;
  ({double lat, double lon, double zoom, double bearing})? at;
}

@visibleForTesting
class JourneysMapScreenState extends State<JourneysMapScreen> {
  static const _source = 'journeys';
  static const _edge = 'journeys-edge', _line = 'journeys-line';
  static const _pickedEdge = 'picked-edge', _pickedLine = 'picked-line';

  JourneyRepo get repo => widget.services.repo;
  final _picker = JourneyPicker();
  final Set<int> _cats = {};
  List<Category> _categories = const [];
  List<_Track> _tracks = const [];

  MapLibreMapController? _map;
  bool _styleReady = false;
  bool _fitted = false;

  /// The same place as a landscape, over the flat map. Null: flat.
  _Land? _land;
  final _hills = GlobalKey<Terrain3dState>();
  int _loads = 0;

  final _hillLines = HillsOnMap();

  bool get _dark => widget.services.settings?.mapStyle == MapStyle.dark;

  /// What the current style was built from, so it is rebuilt only on change.
  MapLook? _styleOf;
  String? _style;

  @override
  void initState() {
    super.initState();
    widget.services.journeysChanged.addListener(_load);
    widget.services.maps?.addListener(_restyle);
    widget.services.settings?.addListener(_restyle);
    _restyle();
    _load();
  }

  @override
  void dispose() {
    widget.services.journeysChanged.removeListener(_load);
    widget.services.maps?.removeListener(_restyle);
    widget.services.settings?.removeListener(_restyle);
    _hillLines.dispose();
    super.dispose();
  }

  Future<void> _restyle() async {
    final want = HillsOnMap.lookFor(widget.services.maps, widget.services.settings);
    if (want == _styleOf) return;
    _styleOf = want;
    final style = await _hillLines.restyle(want, () => mounted && want == _styleOf);
    if (style == null || !mounted) return;
    setState(() {
      _style = style;
      _styleReady = false;
    });
  }

  Future<void> _load() async {
    final mine = ++_loads;
    final cats = await repo.categories();
    final js = await repo.list(categoryIds: _cats);
    final tracks = <_Track>[];
    for (final j in js) {
      final pts = await repo.points(j.id);
      // Thin out long trails: plenty for drawing many lines at once.
      final step = (pts.length / 2000).ceil().clamp(1, 1 << 30);
      tracks.add(_Track(j, [
        for (final DrawnLine(points: part)
            in drawnOnce(pts, RouteLeg.single))
          [
            for (var i = 0; i < part.length; i += step)
              LatLng(part[i].lat, part[i].lon),
            if (part.isNotEmpty && (part.length - 1) % step != 0)
              LatLng(part.last.lat, part.last.lon),
          ],
      ]));
    }
    // A newer load (quick filter taps) has taken over.
    if (!mounted || mine != _loads) return;
    setState(() {
      _categories = cats;
      _tracks = tracks;
      _picker.keepOnly({for (final t in tracks) t.journey.id});
    });
    await _draw();
    if (!_fitted) await _fitAll();
  }

  Color _colorOf(Journey j) => colorOf(_categories
          .where((c) => c.id == j.categoryId)
          .firstOrNull
          ?.color ??
      0xFFFF6B00);

  Map<String, dynamic> _geoJson() => {
        'type': 'FeatureCollection',
        'features': [
          for (final t in _tracks)
            if (t.points.length >= 2)
              {
                'type': 'Feature',
                'id': t.journey.id,
                'properties': {
                  'jid': t.journey.id,
                  'color': _hex(_colorOf(t.journey)),
                },
                'geometry': {
                  'type': 'MultiLineString',
                  'coordinates': [
                    for (final part in t.parts)
                      if (part.length >= 2)
                        [for (final p in part) [p.longitude, p.latitude]],
                  ],
                },
              },
        ],
      };

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Future<void> _onStyleLoaded() async {
    final map = _map;
    if (map == null) return;
    await map.addGeoJsonSource(_source, _geoJson());
    for (final (id, props) in [
      (_edge, _props(width: 7, edge: true, faded: false)),
      (_line, _props(width: 4, edge: false, faded: false)),
      (_pickedEdge, _props(width: 10, edge: true, faded: false)),
      (_pickedLine, _props(width: 6.5, edge: false, faded: false)),
    ]) {
      await map.addLineLayer(
        _source,
        id,
        props,
        enableInteraction: false,
        filter: id == _pickedEdge || id == _pickedLine ? _onlyJourney(-1) : null,
      );
    }
    _styleReady = true;
    if (_map case final map?) _hillLines.ready(map);
    await _highlight();
    if (!_fitted) await _fitAll();
  }

  static List<Object> _onlyJourney(int id) => [
        '==',
        ['get', 'jid'],
        id,
      ];

  LineLayerProperties _props(
          {required double width, required bool edge, required bool faded}) =>
      LineLayerProperties(
        lineColor: edge ? '#FFFFFF' : ['get', 'color'],
        lineWidth: width,
        lineOpacity: faded ? (edge ? 0.0 : 0.28) : 1.0,
        lineCap: 'round',
        lineJoin: 'round',
      );

  void _in3d(String js) => _hills.currentState?.run(js);

  /// The offline files with the ground at this place.
  _Land? _landAt(double lat, double lon) {
    final map = widget.services.maps?.regionFor(lat, lon);
    final ground = widget.services.maps?.terrainFor(lat, lon);
    return map == null || ground == null
        ? null
        : _Land(map.path, ground.path);
  }

  void _show3d() {
    if (_map?.cameraPosition case final at?) show3dAt(at);
  }

  @visibleForTesting
  void show3dAt(CameraPosition at) {
    final land = _landAt(at.target.latitude, at.target.longitude);
    if (land == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
            content: Text('No heights for this place. 3D needs an offline map '
                'and a height file here.')));
      return;
    }
    setState(() => _land = land
      ..at = (
        lat: at.target.latitude,
        lon: at.target.longitude,
        zoom: at.zoom,
        bearing: at.bearing
      ));
  }

  /// Flat again, where you were looking.
  Future<void> _show2d() async {
    final at = _land?.at;
    setState(() => _land = null);
    if (at == null) return;
    await _map?.moveCamera(CameraUpdate.newCameraPosition(CameraPosition(
        target: LatLng(at.lat, at.lon), zoom: at.zoom, bearing: at.bearing)));
  }

  Future<String?> _scene(MapFiles files) async {
    final at = _land?.at;
    if (at == null) return null;
    final layers = await mountainLayers3d(
        dark: _dark, calm: widget.services.settings?.calmRoads ?? true);
    if (!mounted) return null;
    return 'showJourneys(${jsonEncode({
          'journeys': _geoJson(),
          'at': {
            'center': [at.lon, at.lat],
            'zoom': at.zoom,
            'bearing': at.bearing,
          },
          'picked': _picker.selected ?? -1,
          'layers': layers,
          'top': MediaQuery.paddingOf(context).top + 60,
          'dark': _dark,
          'mapMaxZoom': files.mapMaxZoom,
          'terrainMaxZoom': files.terrainMaxZoom,
        })})';
  }

  void _from3d(Map<dynamic, dynamic> m) {
    if (m['tapped'] case final List<dynamic> ids) {
      onJourneysTapped([for (final n in ids) (n as num).toInt()]);
    }
    if (m['at'] case final Map<dynamic, dynamic> at) {
      double n(String k) => (at[k] as num).toDouble();
      _land?.at =
          (lat: n('lat'), lon: n('lon'), zoom: n('zoom'), bearing: n('bearing'));
    }
  }

  /// What changed while the page was still starting.
  void _caughtUp() {
    _in3d('setJourneys(${jsonEncode(_geoJson())})');
    _in3d('pick(${_picker.selected ?? -1})');
  }

  Future<void> _draw() async {
    _in3d('setJourneys(${jsonEncode(_geoJson())})');
    if (!_styleReady) return;
    await _map?.setGeoJsonSource(_source, _geoJson());
    await _highlight();
  }

  /// Bold line for the picked journey, the rest faded.
  Future<void> _highlight() async {
    _in3d('pick(${_picker.selected ?? -1})');
    final map = _map;
    if (map == null || !_styleReady) return;
    final id = _picker.selected;
    final faded = id != null;
    await map.setLayerProperties(
        _edge, _props(width: 7, edge: true, faded: faded));
    await map.setLayerProperties(
        _line, _props(width: 4, edge: false, faded: faded));
    await map.setLayerFilter(_pickedEdge, _onlyJourney(id ?? -1));
    await map.setLayerFilter(_pickedLine, _onlyJourney(id ?? -1));
  }

  Future<void> _fitAll() => _fit([for (final t in _tracks) ...t.points]);

  Future<void> _fit(List<LatLng> pts) async {
    final map = _map;
    if (pts.length < 2 || map == null || !_styleReady) return;
    _fitted = true;
    var s = pts.first.latitude, n = s;
    var w = pts.first.longitude, e = w;
    for (final p in pts) {
      s = min(s, p.latitude);
      n = max(n, p.latitude);
      w = min(w, p.longitude);
      e = max(e, p.longitude);
    }
    // A very short walk still gets some surroundings.
    const least = 0.0015;
    if (n - s < least) (s, n) = (s - least / 2, n + least / 2);
    if (e - w < least) (w, e) = (w - least / 2, e + least / 2);
    if (_land != null) {
      _in3d('fit(${jsonEncode([w, s, e, n])})');
      return;
    }
    await map.animateCamera(CameraUpdate.newLatLngBounds(
      LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)),
      left: 40,
      right: 40,
      top: 130,
      bottom: 60,
    ));
  }

  Future<void> _onMapClick(Point<double> at, LatLng _) async {
    final map = _map;
    if (map == null || !_styleReady) return;
    final found = await map.queryRenderedFeaturesInRect(
      Rect.fromCircle(center: Offset(at.x, at.y), radius: 16),
      const [_line],
      null,
    );
    if (!mounted) return;
    onJourneysTapped([
      for (final f in found)
        ((f as Map)['properties'] as Map)['jid'] as num,
    ].map((n) => n.toInt()));
  }

  @visibleForTesting
  void onJourneysTapped(Iterable<int> ids) {
    setState(() => _picker.tapped(ids));
    _highlight();
  }

  void _change(void Function() pick) {
    setState(pick);
    _highlight();
  }

  void _open(Widget screen) => Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final picked = _tracks
        .where((t) => t.journey.id == _picker.selected)
        .firstOrNull
        ?.journey;
    final background = Theme.of(context).colorScheme.surfaceContainerLow;
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: background)),
          // Widget tests have no native map.
          if (_style != null && widget.services.showTiles)
            MapLibreMap(
              styleString: _style!,
              initialCameraPosition: const CameraPosition(
                  target: LatLng(37.9838, 23.7275), zoom: 11),
              minMaxZoomPreference:
                  const MinMaxZoomPreference(minMapZoom, maxMapZoom),
              tiltGesturesEnabled: false,
              trackCameraPosition: true,
              compassViewPosition: CompassViewPosition.topRight,
              compassViewMargins: Point(16, top + 64),
              attributionButtonPosition: AttributionButtonPosition.bottomLeft,
              onMapCreated: (c) => _map = c,
              onStyleLoadedCallback: _onStyleLoaded,
              onCameraIdle: _hillLines.moved,
              onMapClick: _onMapClick,
            ),
          if (_land case final land?)
            Positioned.fill(
              child: Terrain3d(
                key: _hills,
                mapPath: land.map,
                terrainPath: land.ground,
                scene: _scene,
                onReady: _caughtUp,
                onMessage: _from3d,
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            top: top + 8,
            child: SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final c in _categories)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        avatar: CircleAvatar(backgroundColor: colorOf(c.color)),
                        label: Text(c.name),
                        selected: _cats.contains(c.id),
                        onSelected: (on) {
                          on ? _cats.add(c.id) : _cats.remove(c.id);
                          _load();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_tracks.isEmpty)
            const Center(
              child: Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Saved journeys will appear here.'),
                ),
              ),
            ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FloatingActionButton.small(
                  key: const Key('map_3d'),
                  heroTag: 'map_3d',
                  tooltip: _land == null ? 'See the hills in 3D' : 'Flat map',
                  onPressed: _land == null ? _show3d : _show2d,
                  child: Text(_land == null ? '3D' : '2D',
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                const SizedBox(height: 12),
                FloatingActionButton.small(
                  heroTag: 'fit_all',
                  tooltip: 'Show all',
                  onPressed: _fitAll,
                  child: const Icon(Icons.fit_screen),
                ),
                if (picked != null) ...[
                  const SizedBox(height: 12),
                  _PickedCard(
                    journey: picked,
                    color: _colorOf(picked),
                    position: _picker.position,
                    count: _picker.count,
                    onPrevious: () => _change(_picker.previous),
                    onNext: () => _change(_picker.next),
                    onClose: () => _change(_picker.clear),
                    onOpen: () => _open(JourneyDetailScreen(
                        services: widget.services, journeyId: picked.id)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The highlighted journey: its numbers, and arrows when several trails run
/// over the tapped spot.
class _PickedCard extends StatelessWidget {
  const _PickedCard({
    required this.journey,
    required this.color,
    required this.position,
    required this.count,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
    required this.onOpen,
  });

  final Journey journey;
  final Color color;
  final int position, count;
  final VoidCallback onPrevious, onNext, onClose, onOpen;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      key: Key('map_journey_${journey.id}'),
      margin: EdgeInsets.zero,
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(radius: 7, backgroundColor: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(journey.name,
                      style: t.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                IconButton(
                  tooltip: 'Show all journeys again',
                  icon: const Icon(Icons.close),
                  onPressed: onClose,
                ),
              ],
            ),
            Text(formatDate(journey.startedAt),
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            JourneyNumbers(journey),
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton(onPressed: onOpen, child: const Text('Open')),
                const Spacer(),
                if (count > 1) ...[
                  IconButton(
                    tooltip: 'Previous journey here',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: onPrevious,
                  ),
                  Text('$position of $count'),
                  IconButton(
                    tooltip: 'Next journey here',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: onNext,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
