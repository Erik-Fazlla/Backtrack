import 'package:flutter/material.dart';

import '../../app_services.dart';
import '../../core/drawn_once.dart';
import '../../core/geo.dart';
import '../../core/route.dart';
import '../../services/recorder.dart';
import '../map/trail_view.dart';

/// What the app is doing now, and above all: does it warn you?
class WalkState extends StatelessWidget {
  const WalkState({super.key, required this.services});
  final AppServices services;

  static const on = Color(0xFF15803D);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([services.recorder, services.follower]),
    builder: (context, _) {
      final s = _now();
      if (s == null) return const SizedBox.shrink();
      final (icon, title, text, color) = s;
      final cs = Theme.of(context).colorScheme;
      return Padding(
        key: const Key('walk_state'),
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: cs.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            // A coloured edge when it matters: warnings on, or no GPS.
            side: BorderSide(
              color: color ?? cs.outline,
              width: color == null ? 1 : 2,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: color ?? const Color(0xFF5C6662),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 18, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(text, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  (IconData, String, String, Color?)? _now() {
    final rec = services.recorder, f = services.follower;
    final recording = rec.state == RecState.recording;
    if (f.active && f.gpsLost) {
      return (
        Icons.gps_off,
        'No GPS signal',
        'No off-trail warnings until it is back.',
        const Color(0xFFB91C1C),
      );
    }
    if (f.active) {
      return (
        Icons.notifications_active,
        services.guidingHome ? 'Taking you back · warnings on' : 'Warnings on',
        services.guidingHome
            ? 'You are warned if you leave the trail. Ends by itself at the start.'
            : 'You are warned if you leave the trail you follow.',
        on,
      );
    }
    if (recording) {
      return (
        Icons.notifications_off,
        'Recording · warnings off',
        rec.moving || rec.settling
            ? 'Heading home? Press Take me back to be warned.'
            : 'Standing still: the line goes on when you walk.',
        null,
      );
    }
    if (rec.state == RecState.stopped && rec.canResume) {
      return (
        Icons.pause,
        'Stopped · not recording',
        'Choose before you walk on. Both keep the same journey.',
        null,
      );
    }
    return null;
  }
}

/// What the lines on the map mean: only the kinds you can see, and nothing
/// while there is only one.
class LineKey extends StatelessWidget {
  const LineKey({
    super.key,
    required this.points,
    required this.legs,
    this.stepsBack = false,
  });
  final List<TrackPoint> points;
  final List<RouteLeg> legs;
  final bool stepsBack;

  @override
  Widget build(BuildContext context) {
    final kinds = [
      if (hasWayBack(legs) && drawnOnce(points, legs).any((l) => l.back)) ...[
        (TrailView.outColor, 'Your trail', false),
        (TrailView.backColor, 'Different way back', false),
      ],
      if (points.any((p) => p.gap))
        (const Color(0xFF7A8C9E), 'Not recorded', true),
      if (stepsBack) (TrailView.outColor, 'Back to the trail', true),
    ];
    if (kinds.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('line_key'),
      padding: const EdgeInsets.only(bottom: 8),
      // Readable on top of the full-screen map too.
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 16,
            runSpacing: 4,
            children: [
              for (final (color, name, dashed) in kinds)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < (dashed ? 3 : 1); i++)
                      Container(
                        width: dashed ? 5 : 20,
                        height: 5,
                        margin: EdgeInsets.only(right: dashed ? 3 : 0),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    const SizedBox(width: 6),
                    Text(name, style: Theme.of(context).textTheme.labelMedium),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A button's name, and under it what you get.
class TwoLines extends StatelessWidget {
  const TwoLines(this.name, this.what, {super.key});
  final String name, what;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name),
        Text(
          what,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
        ),
      ],
    ),
  );
}
