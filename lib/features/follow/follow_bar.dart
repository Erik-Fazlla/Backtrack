import 'package:flutter/material.dart';

import '../../app_services.dart';
import '../journeys/format.dart';
import 'follow_screen.dart';
import 'new_destination_button.dart';

/// "Still guiding you" bar over the tabs. Tap to go back to the guiding
/// screen, or stop from here.
class FollowBar extends StatelessWidget {
  const FollowBar({super.key, required this.services, this.bottomInset = false});
  final AppServices services;

  /// Nothing below this bar: keep clear of the phone's navigation bar.
  final bool bottomInset;

  Future<void> _stop(BuildContext context) async {
    final home = services.guidingHome;
    if (home && !await confirmStopAll(context)) return;
    await services.follower.stop();
    if (home) await services.recorder.stop();
  }

  @override
  Widget build(BuildContext context) {
    final f = services.follower;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) {
        final left = f.remainingM;
        final warn = f.offTrail || f.wrongWay || f.gpsLost;
        final fg = warn ? cs.onError : cs.onPrimaryContainer;
        final text = f.gpsLost
            ? 'No GPS signal'
            : f.offTrail
            ? 'Off trail, ${f.pos!.offTrailM.round()} m'
            : f.wrongWay
            ? 'Wrong way'
            : left == null
            ? 'Guiding you'
            : 'Guiding you · ${formatDistance(left)} left';
        return Material(
          key: const Key('follow_bar'),
          color: warn ? cs.error : cs.primaryContainer,
          child: SafeArea(
            top: false,
            bottom: bottomInset,
            child: InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => FollowScreen(
                    services: services,
                    trail: f.trail,
                    title: f.title,
                    color: Color(f.color),
                    towardStart: f.towardStart,
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(left: 16, right: 8),
                child: Row(
                  children: [
                    Icon(Icons.navigation, color: fg),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        text,
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _stop(context),
                      style: TextButton.styleFrom(
                        foregroundColor: fg,
                        minimumSize: const Size(64, 48),
                      ),
                      child: const Text('Stop'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
