import 'package:flutter/material.dart';

import '../../app_services.dart';
import '../map/trail_view.dart';
import '../record/walk_state.dart';

/// On the way back: go somewhere else first. The same journey goes on.
class NewDestinationButton extends StatelessWidget {
  const NewDestinationButton({
    super.key,
    required this.services,
    this.height = 48,
    this.leave = false,
  });
  final AppServices services;
  final double height;

  /// Leave the guiding screen: it has nothing to show until you turn back.
  final bool leave;

  Future<void> _go(BuildContext context) async {
    final nav = Navigator.of(context);
    await services.newDestination();
    if (leave && nav.mounted) nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: FilledButton.icon(
      key: const Key('new_destination'),
      onPressed: () => _go(context),
      icon: const Icon(Icons.alt_route),
      label: height > 50
          ? const TwoLines('New destination', 'Warnings stop')
          : const Text('New destination'),
      // Blue like the way out on the map.
      style: FilledButton.styleFrom(
        backgroundColor: TrailView.outColor,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: TextStyle(
          fontSize: height > 50 ? 17 : 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

/// Being led home by a recording: Stop ends both.
Future<bool> confirmStopAll(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Stop guiding and recording?'),
        content: const Text('You are not back yet. After Stop nothing is '
            'recorded and nothing warns you. At the start it stops by itself.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep going'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Stop'),
          ),
        ],
      ),
    ) ??
    false;
