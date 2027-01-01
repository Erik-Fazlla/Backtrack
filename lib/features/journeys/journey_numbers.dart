import 'package:flutter/material.dart';

import '../../services/journey_repo.dart';
import 'format.dart';

/// How far (big), how long and how much climbing.
class JourneyNumbers extends StatelessWidget {
  const JourneyNumbers(this.journey, {super.key});
  final Journey journey;

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 18, fontWeight: FontWeight.w700);
    // One line, also for a long day or large text on the phone.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        spacing: 12,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            formatDistance(journey.distanceM),
            style: const TextStyle(
              fontSize: 30,
              height: 1,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(formatDuration(journey.durationS), style: small),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.trending_up, size: 18),
              const SizedBox(width: 3),
              Text('${journey.gainM.toStringAsFixed(0)} m', style: small),
            ],
          ),
        ],
      ),
    );
  }
}
