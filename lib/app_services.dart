import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core/geo.dart';
import 'services/app_settings.dart';
import 'services/gps_monitor.dart';
import 'services/ground_altitude.dart';
import 'services/heading_service.dart';
import 'services/journey_repo.dart';
import 'services/location_service.dart';
import 'services/offline_maps.dart';
import 'services/recorder.dart';
import 'services/trail_follower.dart';
import 'services/trail_voice.dart';

/// Everything the screens need, created once in main().
class AppServices {
  AppServices({
    required this.recorder,
    required this.repo,
    this.location,
    this.settings,
    this.maps,
    this.gps,
    this.heading,
    this.voice,
    TrailFollower? follower,
    this.showTiles = true,
  }) : follower =
           follower ??
           TrailFollower(positions: () => const Stream<TrackPoint>.empty()) {
    this.follower.addListener(_stopWhenHome);
    recorder.addListener(_updateSaved);
    _updateSaved();
  }

  bool _updating = false;

  /// Saved, then walked on: once stopped, the journey in the Library gets the
  /// rest too, instead of a second journey next to it.
  Future<void> _updateSaved() async {
    final id = recorder.savedId;
    if (_updating ||
        id == null ||
        recorder.state != RecState.stopped ||
        !recorder.changedSinceSaved) {
      return;
    }
    _updating = true;
    var done = false;
    try {
      final points = recorder.points;
      final there = await repo.replaceTrail(id, points, recorder.legs);
      if (recorder.savedId == id) {
        // Deleted from the Library meanwhile: it can be saved again.
        recorder.markSaved(there ? id : null, points.length);
      }
      await correctSavedAltitudes(this);
      notifyJourneysChanged();
      done = true;
    } catch (e) {
      // Nothing is lost: tried again at the next start.
      debugPrint('[save] update failed: $e');
    } finally {
      _updating = false;
    }
    // Walked on and stopped again in the meantime.
    if (done) await _updateSaved();
  }

  /// Back at the start: the journey is complete, so the drive home is not
  /// recorded. Also with the phone locked.
  void _stopWhenHome() {
    if (follower.arrived &&
        !follower.active &&
        follower.towardStart &&
        recorder.isHome(follower.trail)) {
      unawaited(recorder.stop());
    }
  }

  /// Being led home by the recording that is running.
  bool get guidingHome => follower.active && recorder.isHome(follower.trail);

  /// Walk on to somewhere new. It is recorded into the same journey; warnings
  /// pause until you want to go home again.
  Future<void> newDestination() async {
    recorder.turnTo(back: false);
    await follower.stop();
  }

  /// The app was closed by the phone on the way back: go on guiding.
  Future<void> resumeGuiding() async {
    if (!recorder.active || !recorder.goingBack || follower.active) return;
    final h = recorder.home;
    if (h.line.length < 2) return;
    await follower.start(
      trail: h.line,
      title: 'Back to start',
      alongM: h.alongM,
      underWay: recorder.underWayBack,
    );
  }

  final Recorder recorder;
  final JourneyRepo repo;

  /// Null in widget tests (no GPS, no permissions).
  final LocationService? location;
  final AppSettings? settings;
  final OfflineMaps? maps;

  /// GPS warm-up before Record (null in tests).
  final GpsMonitor? gps;

  /// Compass direction for the beam / follow arrow (null in tests).
  final HeadingService? heading;

  /// Spoken directions (null in tests).
  final TrailVoice? voice;

  /// Take me back / Follow. Keeps going when its screen is closed.
  final TrailFollower follower;

  /// False in widget tests (no network).
  final bool showTiles;

  /// Bumped whenever journeys are added, renamed, recoloured or deleted,
  /// so the Library and Map tabs refresh.
  final journeysChanged = ValueNotifier<int>(0);
  void notifyJourneysChanged() => journeysChanged.value++;
}
