import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app_services.dart';
import 'features/follow/follow_bar.dart';
import 'features/journeys/journeys_map_screen.dart';
import 'features/journeys/library_screen.dart';
import 'features/record/record_screen.dart';
import 'look.dart';
import 'services/app_settings.dart';
import 'services/chip_gps.dart';
import 'services/gps_monitor.dart';
import 'services/guide_alerts.dart';
import 'services/ground_altitude.dart';
import 'services/heading_service.dart';
import 'services/journey_repo.dart';
import 'services/location_service.dart';
import 'services/offline_maps.dart';
import 'services/recorder.dart';
import 'services/track_store.dart';
import 'services/trail_follower.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Edge-to-edge: draw behind the status and navigation bars, which stay
  // transparent (no white strip under the app). Widgets keep their content
  // clear of the bars via SafeArea / NavigationBar insets.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Portrait only: one-handed use on a trail; in landscape the map had no
  // room left next to the stats and buttons.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      systemStatusBarContrastEnforced: false,
    ),
  );
  // App-specific external storage (Android/data/<app>/files): private to the
  // app on the phone, but reachable from the PC (Android Studio Device
  // Explorer / adb) for GPS logs, maps and database backups.
  final base =
      await getExternalStorageDirectory() ??
      await getApplicationDocumentsDirectory();
  final settings = AppSettings(File('${base.path}/settings.json'));
  await settings.load();
  final maps = OfflineMaps(Directory('${base.path}/maps'));
  await maps.scan();
  final repo = await JourneyRepo.open('${base.path}/journeys.db');
  final location = LocationService();
  final recorder = Recorder(
    store: TrackStore(Directory('${base.path}/sessions')),
    // Android's fused location (what geolocator uses on Android 12+; the
    // same source as Strava).
    positions: location.positions,
    sessionMeta: () => {'gpsMode': 'fused', 'app': 'backtrack-v0.1'},
  );
  // If the app was killed mid-recording, pick the trail back up.
  await recorder.restore();
  final last = recorder.points.isEmpty ? null : recorder.points.last;
  maps.useFor(last?.lat, last?.lon);
  final chip = ChipGps(logDir: Directory('${base.path}/sessions'));
  late final GpsMonitor gps;
  final heading = HeadingService();
  final follower = TrailFollower(
    positions: location.positions,
    releaseGps: () => gps.stop(),
    alerts: PhoneGuideAlerts(),
    chip: () => chip.me,
    phoneDirection: () => heading.raw,
    onWalking: heading.walking,
    inFront: () =>
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    logDir: Directory('${base.path}/sessions'),
  );
  // While guiding, the indicator listens in instead of opening its own GPS.
  gps = GpsMonitor(
    positions: () => follower.active
        ? follower.fixes
        : location.positions(background: false),
  );
  void runChip() => chip.run(recorder.active || follower.active);
  recorder.addListener(runChip);
  follower.addListener(runChip);
  runChip();
  final services = AppServices(
    recorder: recorder,
    repo: repo,
    location: location,
    settings: settings,
    maps: maps,
    gps: gps,
    follower: follower,
    heading: heading,
  );
  runApp(BacktrackApp(services: services));
  await services.resumeGuiding();
}

class BacktrackApp extends StatelessWidget {
  const BacktrackApp({super.key, required this.services});
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFFFF6B00);
    return MaterialApp(
      title: 'Backtrack',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: AppShell(services: services),
    );
  }
}

/// Record · Library · Map tabs. Tabs stay alive so a recording keeps its
/// screen state while you browse.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.services});
  final AppServices services;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _tab = 0;

  /// The native map starts the first time the Map tab is opened, not with
  /// the app.
  bool _mapOpened = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    // Guiding may have been resumed before this screen existed.
    _guiding = widget.services.follower.active;
    WidgetsBinding.instance.addObserver(this);
    widget.services.recorder.addListener(_onRecorder);
    widget.services.follower.addListener(_onFollower);
    widget.services.settings?.addListener(_onSettings);
    // A height file may have just been added: check saved altitudes with it.
    widget.services.maps?.addListener(_correctAltitudes);
    _correctAltitudes();
    _syncGps();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.services.recorder.removeListener(_onRecorder);
    widget.services.follower.removeListener(_onFollower);
    widget.services.settings?.removeListener(_onSettings);
    widget.services.maps?.removeListener(_correctAltitudes);
    super.dispose();
  }

  void _onSettings() => setState(() {});

  bool _restarting = false;
  Future<void> _restartGps() async {
    if (_restarting) return;
    _restarting = true;
    try {
      await restartGps(widget.services.follower, widget.services.recorder);
    } finally {
      _restarting = false;
    }
  }

  late bool _goingBack = widget.services.recorder.goingBack;

  void _onRecorder() {
    final r = widget.services.recorder;
    if (_goingBack != r.goingBack) {
      _goingBack = r.goingBack;
      // Off to a new destination: show the recording.
      if (!_goingBack && r.active) setState(() => _tab = 0);
    }
    _syncGps();
  }

  bool _guiding = false;

  /// Guiding began or ended: the GPS indicator needs its other source.
  Future<void> _onFollower() async {
    final guiding = widget.services.follower.active;
    if (guiding == _guiding) return;
    setState(() => _guiding = guiding);
    await widget.services.gps?.stop();
    if (mounted) _syncGps();
  }

  bool _correcting = false;
  Future<void> _correctAltitudes() async {
    if (_correcting) return;
    _correcting = true;
    try {
      await correctSavedAltitudes(widget.services);
    } catch (e) {
      debugPrint('[ground] $e');
    } finally {
      _correcting = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      widget.services.follower.noticed('app opened');
      _restartGps();
    }
    _syncGps();
  }

  /// GPS warm-up runs while the app is open and not recording. During a
  /// recording the recorder owns the GPS (and keeps it on in background).
  void _syncGps() {
    // Compass only while the app is on screen (beam, arrow, turn-with-me).
    final heading = widget.services.heading;
    if (_foreground) {
      heading?.start();
    } else {
      heading?.stop();
    }
    final gps = widget.services.gps;
    if (gps == null) return;
    final st = widget.services.recorder.state;
    final recording = st == RecState.recording || st == RecState.waitingForFix;
    if (_foreground && !recording) {
      gps.start();
    } else {
      gps.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.services;
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          RecordScreen(
            recorder: s.recorder,
            location: s.location,
            settings: s.settings,
            maps: s.maps,
            services: s,
            showTiles: s.showTiles,
          ),
          Look(services: s, child: LibraryScreen(services: s)),
          _mapOpened
              ? Look(services: s, child: JourneysMapScreen(services: s))
              : const SizedBox(),
        ],
      ),
      // Full-screen map on the Record tab hides the tab bar.
      bottomNavigationBar: _bottom(
        s,
        (_tab == 0 && (s.settings?.fullMap ?? false))
          ? null
          : _lookOfTab(NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() {
                _tab = i;
                _mapOpened |= i == 2;
              }),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.fiber_manual_record_outlined),
                  selectedIcon: Icon(Icons.fiber_manual_record),
                  label: 'Record',
                ),
                NavigationDestination(
                  icon: Icon(Icons.list_alt_outlined),
                  selectedIcon: Icon(Icons.list_alt),
                  label: 'Library',
                ),
                NavigationDestination(
                  icon: Icon(Icons.map_outlined),
                  selectedIcon: Icon(Icons.map),
                  label: 'Map',
                ),
              ],
            )),
      ),
    );
  }

  /// The tab bar matches the screen above it.
  Widget _lookOfTab(Widget bar) =>
      _tab == 0 ? bar : Look(services: widget.services, child: bar);

  /// While guiding, a bar above the tabs leads back to the guiding screen.
  Widget? _bottom(AppServices s, Widget? tabs) {
    if (!_guiding) return tabs;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FollowBar(services: s, bottomInset: tabs == null),
        ?tabs,
      ],
    );
  }
}
