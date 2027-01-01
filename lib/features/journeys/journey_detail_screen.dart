import 'package:flutter/material.dart';

import '../../app_services.dart';
import '../../core/elevation.dart';
import '../../core/geo.dart';
import '../../core/route.dart';
import '../../look.dart';
import '../../services/display_trail.dart';
import '../../services/ground_altitude.dart';
import '../../services/journey_repo.dart';
import '../follow/follow_screen.dart';
import '../map/map_geometry.dart';
import '../map/trail_view.dart';
import '../record/walk_state.dart';
import 'elevation_chart.dart';
import 'format.dart';
import 'journey_3d_screen.dart';
import 'save_journey_sheet.dart';

/// One saved journey: its line on the map, stats, elevation profile,
/// and Follow / rename / change category / delete.
class JourneyDetailScreen extends StatefulWidget {
  const JourneyDetailScreen(
      {super.key, required this.services, required this.journeyId});
  final AppServices services;
  final int journeyId;

  @override
  State<JourneyDetailScreen> createState() => _JourneyDetailScreenState();
}

class _JourneyDetailScreenState extends State<JourneyDetailScreen> {
  final _map = TrailViewController();

  JourneyRepo get repo => widget.services.repo;
  Journey? _j;
  Category? _cat;
  List<Category> _cats = const [];
  List<TrackPoint> _pts = const [];

  /// What the map draws: snapped to paths when that setting is on.
  List<TrackPoint> _shown = const [];
  List<RouteLeg> _shownLegs = RouteLeg.single;

  /// Going and returning parts.
  List<RouteLeg> _legs = RouteLeg.single;

  /// The trail with real ground heights, for the elevation chart.
  List<TrackPoint> _heights = const [];

  @override
  void initState() {
    super.initState();
    widget.services.settings?.addListener(_reshape);
    _load();
  }

  @override
  void dispose() {
    widget.services.settings?.removeListener(_reshape);
    _map.dispose();
    super.dispose();
  }

  Future<void> _reshape() async {
    final (shown, legs) = await displayRoute(widget.services, _pts, _legs);
    if (!mounted) return;
    setState(() {
      _shown = shown;
      _shownLegs = legs;
    });
  }

  Future<void> _load() async {
    final j = await repo.journey(widget.journeyId);
    final cats = await repo.categories();
    final pts = await repo.points(widget.journeyId);
    final legs = await repo.legs(widget.journeyId);
    if (!mounted) return;
    setState(() {
      _j = j;
      _cats = cats;
      _cat = cats.where((c) => c.id == j?.categoryId).firstOrNull;
      _pts = pts;
      _legs = legs;
      _shown = pts;
      _shownLegs = legs;
      _heights = pts;
    });
    await _reshape();
    final ground = await withGround(widget.services, pts);
    if (ground != null && mounted) setState(() => _heights = ground);
  }

  Future<void> _edit() async {
    final j = _j!;
    final r = await showSaveJourneySheet(
      context,
      categories: _cats,
      defaultName: j.name,
      initialCategoryId: j.categoryId,
      title: 'Edit journey',
      action: 'Save changes',
    );
    if (r == null) return;
    if (r.name.isNotEmpty && r.name != j.name) await repo.rename(j.id, r.name);
    if (r.categoryId != j.categoryId) await repo.setCategory(j.id, r.categoryId);
    widget.services.notifyJourneysChanged();
    await _load();
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "${_j!.name}"?'),
        content: const Text('The trail is removed from this phone. '
            'This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await repo.delete(_j!.id);
    widget.services.notifyJourneysChanged();
    if (mounted) Navigator.pop(context);
  }

  void _follow(bool towardStart) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FollowScreen(
            services: widget.services,
            // In parts: the direct way, not every step there and back.
            trail: _legs.length > 1 || _pts.any((p) => p.gap)
                ? wayHome(_pts, _legs).line : _pts,
            title: _j!.name,
            color: colorOf(_cat?.color ?? 0xFFFF6B00),
            towardStart: towardStart,
          ),
        ),
      );

  List<(double, Color)> _chartParts() => [
        for (final l in _legs)
          (
            trailDistance(_pts.sublist(0, l.start)),
            l.back ? TrailView.backColor : TrailView.outColor,
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final j = _j;
    if (j == null) {
      return Scaffold(
          appBar: AppBar(),
          body: const Center(child: CircularProgressIndicator()));
    }
    final category = colorOf(_cat?.color ?? 0xFFFF6B00);
    final twoWay = hasWayBack(_legs);
    final color = twoWay ? TrailView.outColor : category;
    final t = Theme.of(context).textTheme;
    final (line, legs) =
        _shown.length >= 2 ? (_shown, _shownLegs) : (_pts, _legs);

    return Scaffold(
      appBar: AppBar(
        title: Text(j.name),
        actions: [
          if (Journey3dScreen.available(widget.services, j))
            IconButton(
                tooltip: 'See in 3D',
                icon: const Icon(Icons.terrain),
                onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => Look(
                          services: widget.services,
                          child: Journey3dScreen(
                              services: widget.services,
                              journey: j,
                              color: color),
                        ),
                      ),
                    )),
          IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _edit),
          IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SizedBox(
            height: 280,
            child: line.length < 2
                ? const SizedBox()
                : TrailView(
                    controller: _map,
                    points: line,
                    legs: legs,
                    color: color,
                    maps: widget.services.maps,
                    settings: widget.services.settings,
                    showTiles: widget.services.showTiles,
                    initial: (size) => fitView(line,
                        width: size.width,
                        height: size.height,
                        padding: 32,
                        maxZoom: 17),
                    endPin: TrailPin.finish,
                    canRotate: false,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LineKey(points: line, legs: legs),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                CircleAvatar(radius: 6, backgroundColor: category),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                      '${_cat?.name ?? '—'} · ${formatDate(j.startedAt)}',
                      style: t.bodyMedium,
                      overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              children: [
                _Tile('Distance', formatDistance(j.distanceM)),
                _Tile('Time', formatDuration(j.durationS)),
                _Tile('Climb', '+${j.gainM.toStringAsFixed(0)} m'),
                _Tile('Descent', '−${j.lossM.toStringAsFixed(0)} m'),
                _Tile('Highest',
                    j.maxAltM == null ? '–' : '${j.maxAltM!.toStringAsFixed(0)} m'),
                _Tile('Lowest',
                    j.minAltM == null ? '–' : '${j.minAltM!.toStringAsFixed(0)} m'),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text('Elevation', style: t.titleMedium),
          ),
          if (twoWay)
            Padding(
              key: const Key('two_way'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 20,
                runSpacing: 4,
                children: [
                  for (final (name, back, c) in const [
                    ('Going', false, TrailView.outColor),
                    ('Returning', true, TrailView.backColor),
                  ])
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 20,
                          height: 5,
                          decoration: BoxDecoration(
                            color: c,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text('$name '
                            '${formatDistance(legDistance(_pts, _legs, back: back))}'),
                      ],
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
            child: ElevationChart(
              profile: elevationProfile(_heights),
              color: color,
              parts: twoWay ? _chartParts() : const [],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('follow_start'),
                    onPressed: _pts.length < 2 ? null : () => _follow(true),
                    icon: const Icon(Icons.flag),
                    label: const Text('Follow to start'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pts.length < 2 ? null : () => _follow(false),
                    icon: const Icon(Icons.sports_score),
                    label: const Text('Follow to end'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SizedBox(
      width: (MediaQuery.sizeOf(context).width - 16) / 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          children: [
            Text(value,
                style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            Text(label, style: t.bodySmall),
          ],
        ),
      ),
    );
  }
}
