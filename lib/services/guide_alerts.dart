import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

enum GuideSignal {
  started,
  drifting,
  offTrail,
  wrongWay,
  backOnTrail,
  gpsLost,
  gpsBack,
  arrived,
}

/// Reaches you when you are not looking at the app.
abstract class GuideAlerts {
  Future<void> tell(
    GuideSignal signal, {
    double? awayM,
    String? toward,
    required bool towardStart,
    bool gpsOff = false,

    /// An earlier warning did not turn you round: make a sound as well.
    bool loud = false,
  });
  Future<void> clear();
}

const _compass = [
  'north', 'north-east', 'east', 'south-east', //
  'south', 'south-west', 'west', 'north-west',
];
String compassPoint(double deg) => _compass[((deg % 360) / 45).round() % 8];

/// Title and text for the lock screen, or null for "nothing to show".
(String, String)? guideMessage(
  GuideSignal s, {
  double? awayM,
  String? toward,
  required bool towardStart,
  bool gpsOff = false,
}) {
  final away = awayM == null ? '' : ', ${awayM.round()} m';
  final where = toward == null ? '' : 'The trail is to the $toward. ';
  return switch (s) {
    GuideSignal.drifting => ('Leaving the trail$away', '${where}Tap for the arrow.'),
    GuideSignal.offTrail => ('Off trail$away', '${where}Tap for the arrow.'),
    GuideSignal.wrongWay => (
        'Wrong way',
        'You are walking away from the ${towardStart ? 'start' : 'end'}. '
            'Tap for the arrow.',
      ),
    GuideSignal.gpsLost => gpsOff
        ? ('Location is off', 'Turn it on and open Backtrack to keep guiding.')
        : ('No GPS signal', 'Backtrack cannot warn you until it is back.'),
    GuideSignal.arrived => (
        towardStart ? 'You are back at the start' : 'You reached the end',
        'Guiding has ended.',
      ),
    GuideSignal.started ||
    GuideSignal.backOnTrail ||
    GuideSignal.gpsBack =>
      null,
  };
}

/// [wait, buzz, wait, buzz, ...] in ms. Each one feels different in a pocket.
/// The motor already runs at full power, so stronger means longer.
List<int> guideBuzz(GuideSignal s) => switch (s) {
      GuideSignal.drifting => const [0, 900],
      // Start plays the real warning once, so you know what to expect.
      GuideSignal.started ||
      GuideSignal.offTrail =>
        const [0, 1000, 150, 1000, 150, 1000, 150, 1000, 150, 1000],
      GuideSignal.wrongWay => [
          for (var i = 0; i < 12; i++) ...[i == 0 ? 0 : 150, 250],
        ],
      GuideSignal.gpsLost => const [0, 3500],
      GuideSignal.backOnTrail ||
      GuideSignal.gpsBack =>
        const [0, 150, 150, 150],
      GuideSignal.arrived => const [0, 300, 150, 300, 150, 1000],
    };

/// Vibrates (as an alarm, which Android also allows with the screen off) and
/// shows a message on the lock screen.
class PhoneGuideAlerts implements GuideAlerts {
  static const _channel = MethodChannel('backtrack/guide_alerts');

  @override
  Future<void> tell(
    GuideSignal signal, {
    double? awayM,
    String? toward,
    required bool towardStart,
    bool gpsOff = false,
    bool loud = false,
  }) async {
    // The buzz matters most: it must not wait for, or fail with, the message.
    final buzz = Vibration.vibrate(pattern: guideBuzz(signal));
    final m = guideMessage(signal,
        awayM: awayM,
        toward: toward,
        towardStart: towardStart,
        gpsOff: gpsOff);
    try {
      if (loud) await _channel.invokeMethod('sound');
      m == null
          ? await clear()
          : await _channel
              .invokeMethod('show', {'title': m.$1, 'text': m.$2});
    } finally {
      await buzz;
    }
  }

  @override
  Future<void> clear() => _channel.invokeMethod('clear');
}
