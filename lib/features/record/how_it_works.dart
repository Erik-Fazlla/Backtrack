import 'package:flutter/material.dart';

import '../map/trail_view.dart';

/// The whole app in four steps. Opens once by itself, then from the ? button.
Future<void> showHowItWorks(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const _HowItWorks(),
    );

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  static const _steps = [
    (
      Icons.fiber_manual_record,
      Color(0xFFFF6B00),
      'Record',
      'Press it where you start, then put the phone in your pocket. Your '
          'trail is drawn in blue.',
    ),
    (
      Icons.u_turn_left,
      TrailView.backColor,
      'Take me back',
      'Press it when you turn round. It guides you to the start and warns you '
          'if you leave the trail. Only a different way back is drawn, in green.',
    ),
    (
      Icons.alt_route,
      TrailView.outColor,
      'New destination',
      'Changed your mind on the way back? Recording goes on, warnings stop. '
          'Press Take me back again when you head home.',
    ),
    (
      Icons.stop,
      Color(0xFF475569),
      'Stop',
      'Only for a long break, or to end somewhere else. For a short rest leave '
          'it running. At the start it stops by itself.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          24, 0, 24, 24 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('How Backtrack works',
              style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          for (final (icon, color, name, text) in _steps)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: color,
                    foregroundColor: Colors.white,
                    child: Icon(icon),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name,
                            style: t.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700)),
                        Text(text, style: t.bodyMedium),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Material(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'You are warned only after Take me back, or while you follow a '
                'saved trail. The GPS can be 20 m off or late: always look '
                'around you too.',
                style: t.bodyMedium?.copyWith(
                    color: cs.onErrorContainer, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('how_ok'),
            onPressed: () => Navigator.pop(context),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }
}
