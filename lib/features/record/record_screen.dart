import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../app_services.dart';
import '../../core/elevation.dart';
import '../../core/geo.dart';
import '../../core/gps_readiness.dart';
import '../follow/follow_screen.dart';
import '../follow/new_destination_button.dart';
import '../journeys/format.dart';
import '../journeys/save_journey_sheet.dart';
import '../../core/map_region.dart';
import '../../core/route.dart';
import '../../services/app_settings.dart';
import '../../services/display_trail.dart';
import '../../services/gps_monitor.dart';
import '../../services/location_service.dart';
import '../../services/ground_altitude.dart';
import '../../services/offline_maps.dart';
import '../../services/recorder.dart';
import '../map/report_height.dart';
import '../map/trail_view.dart';
import 'trail_map.dart';
import 'how_it_works.dart';
import 'walk_state.dart';

/// M0 screen: one big button, live trail on a grid, test stats.
class RecordScreen extends StatefulWidget {
  const RecordScreen({
    super.key,
    required this.recorder,
    this.location,
    this.settings,
    this.maps,
    this.services,
    this.showTiles = true,
  });

  /// Repo + navigation targets for Save / Take me back (null in old tests).
  final AppServices? services;
  final Recorder recorder;
  final AppSettings? settings;
  final OfflineMaps? maps;
  final bool showTiles;

  /// Null in widget tests: permissions are skipped.
  final LocationService? location;

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  Recorder get rec => widget.recorder;
  Timer? _ticker;
  bool _batteryOk = true;
  String? _problem;

  @override
  void initState() {
    super.initState();
    rec.addListener(_changed);
    widget.settings?.addListener(_onSettings);
    _lastState = rec.state;
    _reshape();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (rec.state == RecState.recording) setState(() {});
    });
    _checkBattery();
    if (widget.settings?.firstRun ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showHowItWorks(context);
        await widget.settings?.setHowSeen();
      });
    }
  }

  Future<void> _checkBattery() async {
    final loc = widget.location;
    if (loc == null) return;
    final ok = await loc.isBatteryOptimizationIgnored();
    if (mounted) setState(() => _batteryOk = ok);
  }

  /// Stopped trail as drawn (snapped when that setting is on).
  (List<TrackPoint>, List<RouteLeg>)? _shownStopped;
  RecState? _lastState;

  Future<void> _reshape() async {
    final svc = widget.services;
    if (svc == null || rec.state != RecState.stopped) {
      if (_shownStopped != null) setState(() => _shownStopped = null);
      return;
    }
    final pts = rec.points;
    final shown = await displayRoute(svc, pts, rec.legs);
    if (mounted && rec.state == RecState.stopped) {
      setState(() => _shownStopped = shown);
    }
  }

  /// Settings changed: full-screen toggle, snap, style...
  void _onSettings() {
    if (mounted) setState(() {});
    _reshape();
  }

  void _changed() {
    if (rec.state != _lastState) {
      _lastState = rec.state;
      _reshape();
    }
    final p = rec.latest;
    // Switch to the offline map region you are in (cheap when unchanged).
    if (p != null) widget.maps?.useFor(p.lat, p.lon);
    setState(() {});
  }

  @override
  void dispose() {
    rec.removeListener(_changed);
    widget.settings?.removeListener(_onSettings);
    _ticker?.cancel();
    super.dispose();
  }

  /// Location on and allowed; otherwise says what is wrong.
  Future<bool> _locationReady() async {
    final loc = widget.location;
    if (loc != null) {
      final r = await loc.ensureReady();
      if (!mounted) return false;
      if (r != LocationReadiness.ready) {
        setState(
          () => _problem = switch (r) {
            LocationReadiness.serviceOff =>
              'Location is turned off. Turn it on and try again.',
            LocationReadiness.deniedForever =>
              'Location permission is blocked. Allow it in app settings.',
            _ => 'Backtrack needs location permission to record.',
          },
        );
        return false;
      }
    }
    if (_problem != null) setState(() => _problem = null);
    return true;
  }

  /// One tap at a time: two would open the GPS twice.
  bool _busy = false;
  Future<void> _once(Future<void> Function() f) async {
    if (_busy) return;
    _busy = true;
    try {
      await f();
    } finally {
      _busy = false;
    }
  }

  Future<void> _start() => _once(() async {
    if (rec.state == RecState.stopped &&
        rec.points.length >= 2 &&
        (_savedId == null || rec.changedSinceSaved) &&
        !await _confirmNew()) {
      return;
    }
    if (!await _locationReady()) return;
    // Hand over from the warm-up: if it was green the GPS has settled, so
    // record from the first fix; its readings go into the GPS log.
    final gps = widget.services?.gps;
    final ready = gps?.signal == GpsSignal.ready;
    final prelude = gps?.recent ?? const <TrackPoint>[];
    await gps?.stop();
    await rec.start(gpsReady: ready, prelude: prelude);
  });

  Future<bool> _confirmNew() async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Start a new journey?'),
          content: const Text('The last one is not saved and will be lost.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm_new'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Start new'),
            ),
          ],
        ),
      ) ??
      false;

  /// Go on with the stopped journey. False when the GPS is not available.
  Future<bool> _resume({required bool back}) async {
    if (!rec.canResume) {
      setState(() {}); // too long ago by now: show the other buttons
      return false;
    }
    if (!await _locationReady()) return false;
    // The app has one GPS stream: let go of the warm-up first.
    final gps = widget.services?.gps;
    final ready = gps?.signal == GpsSignal.ready;
    await gps?.stop();
    rec.resume(back: back, gpsReady: ready);
    return true;
  }

  Future<void> _shareLog() async {
    final files = await rec.store.latestFiles();
    if (files.isEmpty) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [for (final f in files) XFile(f.path)],
        text: 'Backtrack GPS log',
      ),
    );
  }

  Future<void> _openSettings() async {
    final s = widget.settings!;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      // Scrollable and allowed to grow: the content is taller than half
      // the screen (it overflowed before).
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (c, scroll) => ListenableBuilder(
          listenable: s,
          builder: (c, _) => ListView(
            controller: scroll,
            padding: EdgeInsets.fromLTRB(
              8,
              0,
              8,
              24 + MediaQuery.paddingOf(c).bottom,
            ),
            children: [
              const _SheetTitle('Map style'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<MapStyle>(
                  segments: const [
                    ButtonSegment(
                      value: MapStyle.light,
                      icon: Icon(Icons.light_mode),
                      label: Text('Light'),
                    ),
                    ButtonSegment(
                      value: MapStyle.dark,
                      icon: Icon(Icons.dark_mode),
                      label: Text('Dark'),
                    ),
                  ],
                  selected: {s.mapStyle},
                  onSelectionChanged: (v) => s.setMapStyle(v.first),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('snap_to_paths'),
                value: s.snapToPaths,
                onChanged: s.setSnapToPaths,
                title: const Text('Snap trail to paths'),
                subtitle: const Text(
                  'Draw saved trails on nearby streets and footpaths from '
                  'the offline map. Off-path stretches stay as recorded. '
                  'Display only.',
                ),
              ),
              SwitchListTile(
                key: const Key('turn_with_me'),
                value: s.turnWithMe,
                onChanged: s.setTurnWithMe,
                title: const Text('Turn-with-me map'),
                subtitle: const Text(
                  'Tap the compass button to make the map turn with the '
                  'direction you face. Tap again for north up.',
                ),
              ),
              if (widget.maps != null) ...[
                const Divider(),
                const _SheetTitle('Offline maps'),
                _OfflineMapsSection(maps: widget.maps!),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Id of the journey saved from the current recording (null = not saved).
  int? get _savedId => rec.savedId;

  Future<void> _save() async {
    final svc = widget.services;
    if (svc == null || rec.points.length < 2) return;
    final cats = await svc.repo.categories();
    if (!mounted) return;
    final choice = await showSaveJourneySheet(
      context,
      categories: cats,
      defaultName: 'Journey · ${formatDate(rec.points.first.time)}',
    );
    if (choice == null) return;
    final points = rec.points;
    final id = await svc.repo.save(
      name: choice.name,
      categoryId: choice.categoryId,
      points: points,
      legs: rec.legs,
    );
    rec.markSaved(id, points.length);
    await correctSavedAltitudes(svc);
    svc.notifyJourneysChanged();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Saved "${choice.name.isEmpty ? 'Journey' : choice.name}" to your Library.',
        ),
      ),
    );
  }

  Future<void> _takeMeBack() => _once(() async {
    final svc = widget.services;
    if (svc == null || rec.points.length < 2) return;
    // The way back is recorded too, also after Stop.
    if (rec.canResume && !await _resume(back: true)) return;
    if (!mounted) return;
    rec.turnTo(back: true);
    final home = rec.home;
    unawaited(
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FollowScreen(
            services: svc,
            trail: home.line,
            title: 'Back to start',
            alongM: home.alongM,
            color: TrailView.outColor,
          ),
        ),
      ),
    );
  });

  Future<void> _confirmStop() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Stop recording?'),
        content: Text(
          rec.goingBack
              ? 'You are not back yet. After Stop nothing is recorded and '
                    'nothing warns you. At the start it stops by itself.'
              : 'Just resting? Keep recording: standing still adds nothing to '
                    'the trail. After Stop nothing is recorded until you press '
                    'Take me back or Go further.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep recording'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Stop'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final svc = widget.services;
    if (svc != null && svc.guidingHome) await svc.follower.stop();
    await rec.stop();
  }

  String _duration() {
    if (rec.points.isEmpty) return '0:00';
    // Same start as the saved journey: the first trail point, not the moment
    // Record was pressed (GPS warm-up is not walking time).
    final s = rec.points.first.time;
    final end = rec.state == RecState.recording
        ? DateTime.now().toUtc()
        : rec.points.last.time;
    final d = end.difference(s);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final sec = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$sec' : '${d.inMinutes}:$sec';
  }

  /// "Altitude" label with uphill/downhill over the last 50 m.
  String _slopeLabel() {
    final g = currentGrade(rec.points);
    if (g == null || rec.state != RecState.recording) return 'Altitude';
    return switch (gradeLabel(g)) {
      Slope.uphill => 'Uphill ${g.toStringAsFixed(0)}%',
      Slope.downhill => 'Downhill ${(-g).toStringAsFixed(0)}%',
      Slope.flat => 'Flat',
    };
  }

  String _km(double m) => m < 1000
      ? '${m.toStringAsFixed(0)} m'
      : '${(m / 1000).toStringAsFixed(2)} km';

  @override
  Widget build(BuildContext context) {
    final full = widget.settings?.fullMap ?? false;
    return full ? _buildFull(context) : _buildNormal(context);
  }

  bool get _hasStoppedActions =>
      rec.state == RecState.stopped &&
      rec.points.length >= 2 &&
      widget.services != null;

  /// Take me back / New destination next to Stop.
  bool get _canTurn =>
      rec.state == RecState.recording &&
      rec.points.length >= 2 &&
      widget.services != null;

  /// Live position for the dot: the recorder while recording, otherwise
  /// the GPS warm-up (so you see where you are before pressing Record).
  TrackPoint? get _current {
    final recording =
        rec.state == RecState.recording || rec.state == RecState.waitingForFix;
    if (recording) {
      return rec.latest ?? (rec.points.isEmpty ? null : rec.points.last);
    }
    final warm = widget.services?.gps?.recent;
    return (warm == null || warm.isEmpty) ? null : warm.last;
  }

  /// Keeps the same native map when full screen is switched on and off.
  final _trailKey = GlobalKey(debugLabel: 'trail');

  /// Height of the floating stats and buttons in full screen.
  double _panelHeight = 0;

  /// The map with its overlays (GPS pill, hint, full-screen toggle).
  Widget _mapStack(BuildContext context, {required bool full}) {
    final cs = Theme.of(context).colorScheme;
    final pts = rec.points;
    final safe = MediaQuery.paddingOf(context);
    final topInset = full ? safe.top + 8 : 12.0;
    // Full screen has share / settings in the top row; messages go below it.
    final infoTop = full ? topInset + 52 : topInset;
    final svc = widget.services;
    return Stack(
      children: [
        Positioned.fill(
          child: ListenableBuilder(
            listenable: Listenable.merge([
              ?widget.maps,
              ?widget.settings,
              ?svc?.gps,
            ]),
            builder: (context, _) => TrailMap(
              key: _trailKey,
              points: _shownStopped?.$1 ?? pts,
              legs: _shownStopped?.$2 ?? rec.legs,
              current: _current,
              recording:
                  rec.state == RecState.recording ||
                  rec.state == RecState.waitingForFix,
              showTiles: widget.showTiles,
              maps: widget.maps,
              settings: widget.settings,
              heading: svc?.heading,
              controlsTop: topInset + 52,
              controlsBottom: full ? safe.bottom + 12 + _panelHeight + 12 : 12,
            ),
          ),
        ),
        // Full-screen toggle, top right.
        if (widget.settings != null)
          Positioned(
            right: 12,
            top: topInset,
            child: _RoundButton(
              key: const Key('full_map_toggle'),
              icon: full ? Icons.close_fullscreen : Icons.open_in_full,
              tooltip: full ? 'Exit full screen' : 'Full-screen map',
              onTap: () => widget.settings!.setFullMap(!full),
            ),
          ),
        Positioned(
          left: 12,
          right: 64,
          top: infoTop,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pts.isEmpty || rec.settling)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: Material(
                      color: cs.surface.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          switch (rec.state) {
                            RecState.recording =>
                              'Getting your position… Recording goes on in a '
                                  'moment.',
                            RecState.waitingForFix =>
                              'Getting an accurate position… '
                                  '${rec.warmupProgress}/${rec.warmupRequired}\n'
                                  'Stand still under open sky.',
                            _ =>
                              'Stand at your start until GPS is green,\n'
                                  'then press Record. No signal needed.',
                          },
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                    ),
                  ),
                ),
              if (svc?.gps != null &&
                  (rec.state == RecState.idle || rec.state == RecState.stopped))
                ListenableBuilder(
                  listenable: svc!.gps!,
                  builder: (context, _) => _GpsPill(
                    gps: svc.gps!,
                    onOpenSettings: () =>
                        widget.location?.openLocationSettings(),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _takeMeBackButton({double height = 56}) => SizedBox(
    height: height,
    child: FilledButton.icon(
      key: const Key('take_me_back'),
      onPressed: _takeMeBack,
      icon: const Icon(Icons.u_turn_left),
      label: height < 56
          ? const Text('Take me back')
          : const TwoLines('Take me back', 'With warnings'),
      // Green like the way back on the map.
      style: _bigStyle.copyWith(
        backgroundColor: const WidgetStatePropertyAll(WalkState.on),
      ),
    ),
  );

  /// While recording: turn round, or (being led back) go somewhere else.
  Widget _turnButton() => ListenableBuilder(
    listenable: widget.services!.follower,
    builder: (context, _) => widget.services!.guidingHome
        ? NewDestinationButton(services: widget.services!, height: 64)
        : _takeMeBackButton(height: 64),
  );

  /// The small buttons after Stop.
  Widget _small(
    Key key,
    IconData icon,
    String label,
    VoidCallback? onTap, {
    int flex = 3,
  }) => Expanded(
    flex: flex,
    child: SizedBox(
      height: 48,
      child: FilledButton.tonalIcon(
        key: key,
        onPressed: onTap,
        icon: Icon(icon, size: 20),
        label: Text(label, maxLines: 1, softWrap: false),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      ),
    ),
  );

  Widget _saveButton() => _small(
    const Key('save_journey'),
    _savedId == null ? Icons.bookmark_add_outlined : Icons.check,
    _savedId == null ? 'Save' : 'Saved',
    _savedId == null ? _save : null,
  );

  /// Stopped, and the journey may go on: Stop was only a pause.
  Widget _pausedActions() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Expanded(child: _takeMeBackButton(height: 64)),
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 64,
              child: FilledButton.icon(
                key: const Key('continue_recording'),
                onPressed: () => _once(() async => _resume(back: false)),
                icon: const Icon(Icons.arrow_upward),
                label: const TwoLines('Go further', 'No warnings'),
                style: _bigStyle,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          _saveButton(),
          const SizedBox(width: 8),
          _small(const Key('record'), Icons.add, 'New journey', _start),
        ],
      ),
    ],
  );

  static final _bigStyle = FilledButton.styleFrom(
    backgroundColor: const Color(0xFF1E6FE8),
    foregroundColor: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
  );

  /// What you can do now.
  Widget _actions(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      LineKey(points: rec.points, legs: rec.legs),
      if (widget.services case final svc?) WalkState(services: svc),
      _buttons(context),
    ],
  );

  Widget _buttons(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_hasStoppedActions && rec.canResume) return _pausedActions();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_hasStoppedActions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                if (!rec.isBackAtStart) ...[
                  Expanded(child: _takeMeBackButton(height: 48)),
                  const SizedBox(width: 12),
                ],
                _saveButton(),
              ],
            ),
          ),
        SizedBox(
          width: double.infinity,
          height: _hasStoppedActions ? 48 : 64,
          child: switch (rec.state) {
            RecState.idle || RecState.stopped => FilledButton.icon(
              key: const Key('record'),
              onPressed: _start,
              icon: const Icon(Icons.fiber_manual_record),
              label: Text(
                rec.state == RecState.stopped ? 'New recording' : 'Record',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFF6B00),
                textStyle: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            _ => Row(
              children: [
                if (_canTurn) ...[
                  Expanded(flex: 3, child: _turnButton()),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 64,
                    child: FilledButton.icon(
                      key: const Key('stop'),
                      onPressed: _confirmStop,
                      icon: const Icon(Icons.stop),
                      label: const Text('Stop'),
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.inverseSurface,
                        textStyle: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          },
        ),
      ],
    );
  }

  List<Widget> _banners(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return [
      if (!_batteryOk)
        MaterialBanner(
          content: const Text(
            'Battery optimisation may stop recording when the screen is off.',
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await widget.location?.requestIgnoreBatteryOptimization();
                await _checkBattery();
              },
              child: const Text('Allow'),
            ),
          ],
        ),
      if (_problem != null)
        MaterialBanner(
          backgroundColor: cs.errorContainer,
          content: Text(_problem!),
          actions: [
            TextButton(
              onPressed: () => widget.location?.openAppSettings(),
              child: const Text('Settings'),
            ),
          ],
        ),
    ];
  }

  List<Widget> _appBarActions() => [
    if (rec.state == RecState.stopped)
      IconButton(
        key: const Key('share_log'),
        tooltip: 'Share GPS log',
        icon: const Icon(Icons.ios_share),
        onPressed: _shareLog,
      ),
    IconButton(
      key: const Key('how_it_works'),
      tooltip: 'How it works',
      icon: const Icon(Icons.help_outline),
      onPressed: () => showHowItWorks(context),
    ),
    if (widget.settings != null)
      IconButton(
        key: const Key('settings'),
        tooltip: 'Settings',
        icon: const Icon(Icons.tune),
        onPressed: _openSettings,
      ),
  ];

  Widget _buildNormal(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pts = rec.points;
    final latest = rec.latest;
    final alt = currentAltitude(pts) ?? latest?.altitudeM;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Backtrack'),
        centerTitle: true,
        actions: _appBarActions(),
      ),
      body: SafeArea(
        child: Column(
          children: [
            ..._banners(context),
            Expanded(
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(20),
                ),
                clipBehavior: Clip.antiAlias,
                child: _mapStack(context, full: false),
              ),
            ),
            _Stats(
              items: [
                ('Distance', _km(rec.distanceM)),
                ('Time', _duration()),
                (
                  'GPS ±',
                  rec.lastAccuracyM == null
                      ? '–'
                      : '${rec.lastAccuracyM!.toStringAsFixed(0)} m',
                ),
                (
                  _slopeLabel(),
                  alt == null ? '–' : '${alt.toStringAsFixed(0)} m',
                ),
              ],
            ),
            if (rec.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'GPS error: ${rec.error}',
                  style: TextStyle(color: cs.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: _actions(context),
            ),
          ],
        ),
      ),
    );
  }

  /// Map fills the whole screen; a compact stats card and the buttons
  /// float on top of it.
  Widget _buildFull(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final pts = rec.points;
    final alt = currentAltitude(pts) ?? rec.latest?.altitudeM;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: _mapStack(context, full: true)),
          // Share / settings, top left; GPS pill and hint sit below.
          Positioned(
            left: 8,
            top: MediaQuery.paddingOf(context).top + 4,
            child: Row(
              children: [
                for (final a in _appBarActions())
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Material(
                      color: cs.surface.withValues(alpha: 0.92),
                      shape: const CircleBorder(),
                      child: a,
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: bottom + 12,
            child: ReportHeight(
              onHeight: (h) => setState(() => _panelHeight = h),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ..._banners(context),
                  Material(
                    key: const Key('full_stats'),
                    color: cs.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(18),
                    elevation: 4,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          for (final (label, value) in [
                            ('Time', _duration()),
                            ('Distance', _km(rec.distanceM)),
                            (
                              _slopeLabel(),
                              alt == null ? '–' : '${alt.toStringAsFixed(0)} m',
                            ),
                          ])
                            Expanded(
                              child: Column(
                                children: [
                                  Text(
                                    value,
                                    style: t.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(label, style: t.bodySmall),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _actions(context),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
      shape: const CircleBorder(),
      elevation: 3,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 22)),
      ),
    ),
  );
}

class _Stats extends StatelessWidget {
  const _Stats({required this.items});
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Wrap(
        children: [
          for (final (label, value) in items)
            SizedBox(
              width: (MediaQuery.sizeOf(context).width - 24) / items.length,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 6,
                  horizontal: 4,
                ),
                child: Column(
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        value,
                        style: t.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(label, style: t.bodySmall, maxLines: 1),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
    ),
  );
}

/// Lists downloaded map regions; import a .pmtiles file or delete one.
class _OfflineMapsSection extends StatefulWidget {
  const _OfflineMapsSection({required this.maps});
  final OfflineMaps maps;

  @override
  State<_OfflineMapsSection> createState() => _OfflineMapsSectionState();
}

class _OfflineMapsSectionState extends State<_OfflineMapsSection> {
  bool _busy = false;
  String? _message;

  Future<void> _import() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Pick a .pmtiles map',
    );
    if (picked.isEmpty) return;
    final f = picked.first;
    setState(() {
      _busy = true;
      _message = 'Copying ${f.name}…';
    });
    try {
      final r = await widget.maps.import(f.name, f.readAsByteStream());
      _message = 'Added ${r.name} (${r.sizeLabel}).';
    } on FormatException catch (e) {
      _message = e.message;
    } catch (e) {
      _message = 'Import failed: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _confirmDelete(MapRegion r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${r.name}?'),
        content: Text('Frees ${r.sizeLabel}. You can import it again later.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await widget.maps.delete(r);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.maps,
      builder: (context, _) {
        final regions = widget.maps.regions;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (regions.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'No offline map yet. Import a .pmtiles file '
                  '(e.g. greece.pmtiles) to see the map with no signal.',
                ),
              ),
            for (final r in regions)
              ListTile(
                leading: Icon(
                  widget.maps.active?.path == r.path
                      ? Icons.map
                      : Icons.map_outlined,
                ),
                title: Text(r.name),
                subtitle: Text(
                  '${r.sizeLabel} · detail up to zoom ${r.maxZoom}',
                ),
                trailing: IconButton(
                  tooltip: 'Delete map',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _busy ? null : () => _confirmDelete(r),
                ),
              ),
            for (final r in widget.maps.terrain)
              ListTile(
                leading: const Icon(Icons.terrain),
                title: Text(r.name),
                subtitle: Text('${r.sizeLabel} · hills and altitude'),
                trailing: IconButton(
                  tooltip: 'Delete height file',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _busy ? null : () => _confirmDelete(r),
                ),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text(_message!),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _import,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download),
                label: const Text('Import map file'),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// GPS warm-up status: red searching, amber settling, green ready.
class _GpsPill extends StatelessWidget {
  const _GpsPill({required this.gps, this.onOpenSettings});
  final GpsMonitor gps;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final acc = gps.accuracyM;
    final (Color color, String text) = gps.locationOff
        ? (const Color(0xFF9E9E9E), 'Location is off · tap to turn on')
        : gps.noPermission
        ? (const Color(0xFF9E9E9E), 'GPS off · tap Record to allow location')
        : switch (gps.signal) {
            GpsSignal.searching => (
              const Color(0xFFE53935),
              'Searching for GPS… ${gps.searchingFor.inSeconds} s',
            ),
            GpsSignal.settling => (
              const Color(0xFFFFB300),
              'GPS settling${acc == null ? '' : ' · ±${acc.toStringAsFixed(0)} m'}',
            ),
            GpsSignal.ready => (
              const Color(0xFF2E9E4F),
              'GPS ready${acc == null ? '' : ' · ±${acc.toStringAsFixed(0)} m'}',
            ),
          };
    return Material(
      key: const Key('gps_pill'),
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: gps.locationOff ? onOpenSettings : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: color, blurRadius: 6)],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  text,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
