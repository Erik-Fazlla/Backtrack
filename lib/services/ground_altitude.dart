import 'package:flutter/foundation.dart';

import '../app_services.dart';
import '../core/elevation.dart';
import '../core/geo.dart';
import 'terrain.dart';

/// The trail with altitudes corrected by the offline height file, or null
/// when no height file covers it.
Future<List<TrackPoint>?> withGround(
    AppServices services, List<TrackPoint> pts) async {
  if (pts.isEmpty) return null;
  final file = services.maps?.terrainFor(pts.first.lat, pts.first.lon);
  if (file == null) return null;
  Terrain? t;
  try {
    t = await Terrain.open(file.path);
    final ground = await t.heights(pts);
    if (ground.every((g) => g == null)) return null;
    return groundCorrected(pts, ground);
  } catch (e) {
    debugPrint('[ground] could not read heights: $e');
    return null;
  } finally {
    await t?.close();
  }
}

/// Correct every saved journey that has not been checked yet. Safe to call
/// often: does nothing once all covered journeys are done.
Future<void> correctSavedAltitudes(AppServices services) async {
  if (services.maps?.terrain.isEmpty ?? true) return;
  var changed = false;
  for (final id in await services.repo.withoutGround()) {
    final fixed = await withGround(services, await services.repo.points(id));
    if (fixed == null) continue;
    await services.repo.setGroundElevation(id, elevationStats(fixed));
    changed = true;
  }
  if (changed) services.notifyJourneysChanged();
}
