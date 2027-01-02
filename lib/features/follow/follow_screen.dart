import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app_services.dart';
import '../../core/facing.dart';
import '../../core/geo.dart';
import '../../core/route.dart';
import '../../core/trail_guide.dart';
import '../../look.dart';
import '../../services/display_trail.dart';
import '../../services/location_service.dart';
import '../../services/recorder.dart';
import '../../services/trail_follower.dart';
import '../journeys/format.dart';
import 'direction_dial.dart';
import '../map/map_button.dart';
import '../map/glide.dart';
import '../map/map_compass.dart';
import '../map/map_geometry.dart';
import '../map/report_height.dart';
import '../map/trail_view.dart';
import '../record/walk_state.dart';
import 'new_destination_button.dart';

/// Follow a trail back to its start (or on to its end): your live position
/// on the trail, an arrow along the path, distance left and progress. Works
/// fully offline. The guiding itself is [TrailFollower]: it goes on when this
/// screen is closed or the phone is locked.
class FollowScreen extends StatefulWidget {
  const FollowScreen({
    super.key,
    required this.services,
    required this.trail,
    required this.title,
    this.color = const Color(0xFFFF6B00),
    this.towardStart = true,
    this.alongM,
  });

  /// How far along the trail you are, when known.
  final double? alongM;

  final AppServices services;
  final List<TrackPoint> trail;
  final String title;
  final Color color;
  final bool towardStart;

  @override
  State<FollowScreen> createState() => _FollowScreenState();
}

class _FollowScreenState extends State<FollowScreen> {
  TrailFollower get _f => widget.services.follower;
  final _map = TrailViewController();

  /// Keeps the same native map when full screen is switched on and off.
  final _mapKey = GlobalKey(debugLabel: 'follow map');
  bool _follow = true;
  TrackPoint? _shownMe;

  /// Why guiding could not start (location off, no permission).
  String? _problem;

  /// Height of the guidance panel.
  double _panelHeight = 0;

  /// Drawn line (snapped when that setting is on). Guidance always uses
  /// the recorded trail.
  late List<TrackPoint> _shown = widget.trail;

  @override
  void initState() {
    super.initState();
    displayTrail(widget.services, widget.trail).then((s) {
      if (mounted) setState(() => _shown = s);
    });
    _f.addListener(_moved);
    // After this frame: starting tells the tabs behind this screen.
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _f.removeListener(_moved);
    _map.dispose();
    super.dispose();
  }

  Future<void> _start({bool? towardStart}) async {
    final loc = widget.services.location;
    final ready = _f.active || loc == null
        ? LocationReadiness.ready
        : await loc.ensureReady();
    if (!mounted) return;
    setState(
      () => _problem = switch (ready) {
        LocationReadiness.ready => null,
        LocationReadiness.serviceOff =>
          'Location is turned off. Turn it on to be guided.',
        LocationReadiness.deniedForever =>
          'Location permission is blocked. Allow it in app settings.',
        LocationReadiness.denied =>
          'Backtrack needs location permission to guide you.',
      },
    );
    if (_problem != null) return;
    final fresh = !(_f.active && _f.isOn(widget.trail));
    await _f.start(
      trail: widget.trail,
      title: widget.title,
      color: widget.color.toARGB32(),
      towardStart: towardStart ?? widget.towardStart,
      alongM: fresh ? widget.alongM : null,
    );
  }

  void _moved() {
    final me = _f.me;
    if (me == null || identical(me, _shownMe)) return;
    _shownMe = me;
    // Nothing to draw while the phone is locked.
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    if (_follow) {
      // The gliding dot takes the map along; this only sets the zoom.
      _map.move(me, zoom: math.max(_map.zoom ?? 15, 15));
    }
  }

  Recorder get _rec => widget.services.recorder;

  /// This is the way home of the running recording: it is recorded too.
  bool get _home => _rec.isHome(widget.trail);

  /// ...and it was, until you arrived.
  bool _wasHome = false;

  Object? _lineOf;
  (List<TrackPoint>, List<RouteLeg>)? _lineKept;

  /// The way home, plus what you have walked of it so far.
  (List<TrackPoint>, List<RouteLeg>) get _line {
    if (!_wasHome || !_rec.goingBack) return (_shown, RouteLeg.single);
    // The same list until it grows, or the map draws it again every time.
    final key = (_shown, _rec.points.length);
    if (_lineOf == key) return _lineKept!;
    _lineOf = key;
    return _lineKept = (
      [..._shown, ..._rec.points.skip(_rec.legs.last.start)],
      [const RouteLeg(0, back: false), RouteLeg(_shown.length, back: true)],
    );
  }

  Future<void> _stop() async {
    if (!_f.active) {
      // Could not start, or has ended: only leave. Recording goes on.
    } else if (_home) {
      if (!await confirmStopAll(context)) return;
      await _f.stop();
      await _rec.stop();
    } else {
      await _f.stop();
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.services.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([_f, _rec, ?settings]),
      builder: (context, _) => _layout(context),
    );
  }

  /// The guiding state belongs to this trail (not to an earlier one).
  bool get _mine => _f.isOn(widget.trail);
  bool get _offTrail => _mine && _f.active && _f.offTrail;

  /// Red strip over the map, or null.
  String? get _banner {
    if (!_mine || !_f.active) return null;
    if (_f.gpsLost) return 'No GPS signal. No warnings until it is back.';
    if (_offTrail) {
      return 'Off trail: ${_f.pos!.offTrailM.toStringAsFixed(0)} m away. '
          '${_f.goingBackSteps ? 'Go back the way you came: follow the arrow.' : 'The arrow points straight at the line: go round anything in the way.'}';
    }
    if (_f.wrongWay) {
      return 'Wrong way: you are walking away from the '
          '${_f.towardStart ? 'start' : 'end'}.';
    }
    if (_f.unrecorded) {
      return 'This part was not recorded. The arrow points to where your '
          'trail goes on: choose a safe way.';
    }
    return null;
  }

  /// Only this part follows the compass: redrawing the whole screen, map
  /// included, many times a second made it lag.
  Widget _panel() => ListenableBuilder(
    listenable: Listenable.merge([?widget.services.heading]),
    builder: (context, _) => _panelNow(),
  );

  Widget _panelNow() => _GuidancePanel(
    guide: _mine ? _f.guide : null,
    me: _f.me,
    pos: _f.pos,
    problem: _problem,
    onRetry: _start,
    towardStart: _mine ? _f.towardStart : widget.towardStart,
    arrived: _mine && _f.arrived,
    active: _f.active,
    gpsLost: _mine && _f.gpsLost,
    aim: _mine && !_f.gpsLost ? _f.aim : null,
    facing: facing(
      compassDeg: widget.services.heading?.heading,
      compassErrorDeg: widget.services.heading?.accuracyDeg,
      walkingDeg: _f.walkingDeg,
    ),
    onFlip: (v) => _f.active ? _f.setTowardStart(v) : _start(towardStart: v),
    onStop: _stop,
    home: _home,
    wasHome: _wasHome,
    services: widget.services,
    warned: _banner != null,
    line: _line.$1,
    legs: _line.$2,
    stepsBack: _mine && _f.stepsBack.isNotEmpty,
  );

  /// Some of the map always stays in view.
  Widget _sizedPanel(BuildContext context) => ReportHeight(
    onHeight: (h) => setState(() => _panelHeight = h),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.68,
      ),
      child: _panel(),
    ),
  );

  Widget _layout(BuildContext context) {
    if (_home) _wasHome = true;
    final settings = widget.services.settings;
    final full = settings?.fullMap ?? false;
    final top = MediaQuery.paddingOf(context).top;
    final toggle = settings == null
        ? const SizedBox.shrink()
        : MapButton(
            tooltip: full ? 'Exit full screen' : 'Full-screen map',
            icon: full ? Icons.close_fullscreen : Icons.open_in_full,
            onTap: () => settings.setFullMap(!full),
          );
    if (!full) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _mapArea(context, topInset: 12)),
                  Positioned(
                    right: 12,
                    top: _banner != null ? 84 : 12,
                    child: toggle,
                  ),
                ],
              ),
            ),
            _sizedPanel(context),
          ],
        ),
      );
    }
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: _mapArea(context, topInset: top + 68)),
          Positioned(
            left: 12,
            top: top + 8,
            child: const MapSurface(
              child: SizedBox.square(
                dimension: MapButton.size,
                child: BackButton(),
              ),
            ),
          ),
          Positioned(right: 12, top: top + 8, child: toggle),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: MapSurface(child: _sizedPanel(context)),
          ),
        ],
      ),
    );
  }

  Widget _mapArea(BuildContext context, {required double topInset}) {
    final maps = widget.services.maps;
    final settings = widget.services.settings;
    final cs = Theme.of(context).colorScheme;
    final full = settings?.fullMap ?? false;
    final controlsBottom = full ? _panelHeight + 24 : 12.0;
    final (line, legs) = _line;
    return Stack(
      children: [
        Positioned.fill(
          child: Glide(
            fix: _mine ? _f.me : null,
            active: _mine && _f.active && !_f.gpsLost,
            onMove: (p) {
              if (_follow) _map.move(p);
            },
            builder: (me) => TrailView(
              key: _mapKey,
              controller: _map,
              points: line,
              legs: legs,
              live: _home,
              color: widget.color,
              lineWidth: 6,
              maps: maps,
              settings: settings,
              showTiles: widget.services.showTiles,
              initial: (size) => fitView(
                _shown,
                width: size.width,
                height: size.height,
                maxZoom: 17,
              ),
              me: me,
              showAccuracy: true,
              stepsBack: _mine ? _f.stepsBack : const [],
              heading: widget.services.heading,
              endPin: TrailPin.finish,
              endAt: _shown.lastOrNull,
              creditBottom: controlsBottom,
              onUserMove: () {
                if (_follow) setState(() => _follow = false);
              },
            ),
          ),
        ),
        if (_banner case final text?)
          Positioned(
            left: 12,
            right: 12,
            top: topInset,
            child: Material(
              key: const Key('off_trail_banner'),
              color: cs.error,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  text,
                  style: TextStyle(
                    color: cs.onError,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          right: 12,
          top: topInset + (_banner != null ? 72 : 0) + (full ? 0 : 60),
          child: MapCompass(
            map: _map,
            heading: widget.services.heading,
            turnWithMeEnabled: settings?.turnWithMe ?? false,
          ),
        ),
        Positioned(
          right: 12,
          bottom: controlsBottom,
          child: FloatingActionButton.small(
            heroTag: 'follow_me',
            tooltip: 'Back to me',
            onPressed: () {
              setState(() => _follow = true);
              final me = _f.me;
              if (me != null) _map.move(me, zoom: 16, animate: true);
            },
            child: Icon(_follow ? Icons.my_location : Icons.location_searching),
          ),
        ),
      ],
    );
  }
}

class _GuidancePanel extends StatelessWidget {
  const _GuidancePanel({
    required this.guide,
    required this.me,
    required this.pos,
    required this.towardStart,
    required this.arrived,
    required this.active,
    required this.onFlip,
    required this.onStop,
    required this.onRetry,
    required this.home,
    required this.wasHome,
    required this.services,
    this.problem,
    required this.aim,
    required this.facing,
    required this.gpsLost,
    required this.warned,
    required this.line,
    required this.legs,
    required this.stepsBack,
  });

  /// A warning is on the map already.
  final bool warned;

  /// What is drawn on the map.
  final List<TrackPoint> line;
  final List<RouteLeg> legs;
  final bool stepsBack;

  /// Leading home the recording that is running / that has just ended.
  final bool home, wasHome;
  final AppServices services;

  /// Why guiding could not start.
  final String? problem;
  final Future<void> Function() onRetry;
  final VoidCallback onStop;
  final bool active;

  /// Where the top of the phone points (compass), if available.
  final TrackPoint? aim;
  final ({double deg, FacingFrom from})? facing;
  final bool gpsLost;

  final TrailGuide? guide;
  final TrackPoint? me;
  final TrailPosition? pos;
  final bool towardStart;
  final bool arrived;
  final ValueChanged<bool> onFlip;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final dim = Theme.of(context).colorScheme.onSurfaceVariant;
    final me = this.me, pos = this.pos, guide = this.guide;

    Widget body;
    if (problem != null) {
      body = Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(child: Text(problem!)),
            const SizedBox(width: 8),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      );
    } else if (me == null || pos == null || guide == null) {
      body = const Padding(
        padding: EdgeInsets.all(16),
        child: Text('Waiting for GPS…', textAlign: TextAlign.center),
      );
    } else if (arrived) {
      body = Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          wasHome
              ? 'You are back at the start. Your whole walk is recorded.'
              : towardStart
              ? 'You are back at the start.'
              : 'You reached the end.',
          key: const Key('arrived'),
          style: t.titleLarge,
          textAlign: TextAlign.center,
        ),
      );
    } else {
      final to = facing, aim = this.aim;
      final angle = to == null || aim == null
          ? null
          : relativeAngle(bearingDeg(me, aim), to.deg);
      final remaining = guide.remainingM(pos, towardStart: towardStart);
      final target = towardStart ? guide.trail.first : guide.trail.last;
      final straight = distanceBetween(me, target);
      final pct = towardStart ? 1 - pos.progress : pos.progress;
      body = Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Row(
          children: [
            DirectionDial(child: angle == null
              ? Icon(
                Icons.explore_off,
                key: const Key('no_direction'),
                size: 48,
                color: dim,
              )
              : Transform.rotate(
                angle: angle * math.pi / 180,
                child: Icon(
                  Icons.navigation,
                  key: const Key('guide_arrow'),
                  size: 62,
                  color: const Color(0xFFFF7A1A).withValues(
                    alpha: to!.from == FacingFrom.roughCompass ? 0.45 : 1,
                  ),
                ),
              )),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      formatDistance(remaining),
                      key: const Key('remaining'),
                      style: const TextStyle(
                        fontSize: 50,
                        height: 1,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    'along the trail · ${formatDistance(straight)} straight',
                    style: TextStyle(color: dim),
                  ),
                  Text(
                    gpsLost ? 'no GPS: no arrow until it is back' : switch (to?.from) {
                            FacingFrom.compass => 'arrow = turn this way',
                            FacingFrom.walking => 'arrow = from the way you walk',
                            FacingFrom.roughCompass => 'arrow is rough: move the phone in a figure 8',
                            null => 'finding your direction: walk a few steps',
                          },
                    style: TextStyle(color: dim),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: pct.clamp(0, 1).toDouble(),
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${(pct * 100).clamp(0, 100).toStringAsFixed(0)}% of the way '
                    '${towardStart ? 'back' : 'to the end'}',
                    style: t.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // With very large text this part scrolls, arrow first; the buttons
          // always stay in reach.
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                body,
                LineKey(points: line, legs: legs, stepsBack: stepsBack),
                if (active && !gpsLost && !warned)
                  Padding(
                    key: const Key('warnings_on'),
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.notifications_active,
                            size: 20, color: Look.good(context)),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Warnings on: it rings if you leave the trail, also '
                            'with the phone locked.',
                            style: TextStyle(color: Look.good(context)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (active && services.settings != null)
            _VoiceSwitch(services: services),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: home
                      ? NewDestinationButton(services: services, leave: true)
                      : wasHome
                      ? const SizedBox()
                      : SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: true, label: Text('To start')),
                            ButtonSegment(value: false, label: Text('To end')),
                          ],
                          selected: {towardStart},
                          onSelectionChanged: (v) => onFlip(v.first),
                        ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  key: const Key('stop_guiding'),
                  onPressed: onStop,
                  icon: Icon(active ? Icons.stop : Icons.check),
                  label: Text(active ? 'Stop' : 'Done'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Spoken directions on or off, where you need it: on the way.
class _VoiceSwitch extends StatelessWidget {
  const _VoiceSwitch({required this.services});
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final settings = services.settings!;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([settings, ?services.voice]),
      builder: (context, _) {
        final problem = services.voice?.problem;
        return MergeSemantics(
          child: InkWell(
            onTap: () => settings.setVoice(!settings.voice),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Icon(
                    settings.voice ? Icons.volume_up : Icons.volume_off,
                    size: 22,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      problem ?? 'Spoken directions',
                      style: problem == null
                          ? Theme.of(context).textTheme.titleSmall
                          : null,
                    ),
                  ),
                  Switch(
                    key: const Key('voice'),
                    value: settings.voice,
                    onChanged: settings.setVoice,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
