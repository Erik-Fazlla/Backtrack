import 'package:flutter/foundation.dart';

import '../app_services.dart';
import '../core/geo.dart';
import '../core/path_matcher.dart';
import '../core/route.dart';
import 'path_source.dart';

/// The trail as it should be drawn: snapped onto mapped paths when the
/// "Snap to paths" setting is on and an offline map covers it, otherwise
/// exactly as recorded. Display only — saved points never change.
Future<List<TrackPoint>> displayTrail(
    AppServices services, List<TrackPoint> points) async {
  final on = services.settings?.snapToPaths ?? false;
  final region = services.maps?.active;
  if (!on || region == null || points.length < 2) return points;
  // What was not recorded must not be drawn along a path.
  final parts = splitAtGaps(points);
  if (parts.length > 1) {
    return [
      for (final part in parts) ...await displayTrail(services, part),
    ];
  }
  PathSource? src;
  try {
    src = await PathSource.open(region.path);
    final lines = await src.around(points);
    final shown = snapToPaths(points, lines);
    return points.first.gap
        ? [shown.first.afterGap(), ...shown.skip(1)]
        : shown;
  } catch (e) {
    debugPrint('[snap] failed, showing recorded trail: $e');
    return points;
  } finally {
    await src?.close();
  }
}

/// [displayTrail] for a journey in parts. Snapping changes how many points
/// there are, so each part is snapped alone and the parts are counted again.
Future<(List<TrackPoint>, List<RouteLeg>)> displayRoute(AppServices services,
    List<TrackPoint> points, List<RouteLeg> legs) async {
  if (legs.length == 1) return (await displayTrail(services, points), legs);
  final out = <TrackPoint>[];
  final outLegs = <RouteLeg>[];
  for (final (i, l) in legs.indexed) {
    final to = i + 1 < legs.length ? legs[i + 1].start : points.length;
    outLegs.add(RouteLeg(out.length, back: l.back));
    out.addAll(await displayTrail(services, points.sublist(l.start, to)));
  }
  return (out, outLegs);
}
