import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

enum GuideSignal {
  started,
  drifting,
  offTrail,
  wrongWay,

  /// Reached a part of the trail that was not recorded.
  unrecorded,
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

    /// Go on, like a phone call, until [quiet] or until it is noticed.
    bool ring = false,
  });

  /// End a ringing alarm.
  Future<void> quiet();
  Future<void> clear();

  /// Called when a ringing alarm was noticed on the phone; it has ended.
  set onNoticed(void Function(String how) f);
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
    GuideSignal.unrecorded => (
        'This part was not recorded',
        'The arrow points to where your trail goes on. Choose a safe way.',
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
      GuideSignal.drifting ||
      GuideSignal.unrecorded =>
        const [0, 900, 150, 900],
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

/// How long the alarm sound plays with the buzz, in ms; 0 for none.
///
/// Every warning sounds from the first time on. On the walk of 2026-12-31 the
/// phone buzzed for 5.6 s at full power in the pocket and it was not noticed;
/// the repeat with sound was, but by then the trail was 62 m away.
int guideSound(GuideSignal s) => switch (s) {
      GuideSignal.offTrail ||
      GuideSignal.wrongWay ||
      GuideSignal.gpsLost =>
        4000,
      // Start lets you hear that the alarm volume is up.
      GuideSignal.drifting ||
      GuideSignal.unrecorded ||
      GuideSignal.started =>
        1500,
      GuideSignal.backOnTrail ||
      GuideSignal.gpsBack ||
      GuideSignal.arrived =>
        0,
    };

/// Sounds and vibrates (as an alarm, which Android also allows with the screen off) and
/// shows a message on the lock screen.
class PhoneGuideAlerts implements GuideAlerts {
  static const _channel = MethodChannel('backtrack/guide_alerts');

  @override
  set onNoticed(void Function(String how) f) =>
      _channel.setMethodCallHandler((c) async {
        if (c.method == 'noticed') f('${c.arguments}');
      });

  @override
  Future<void> tell(
    GuideSignal signal, {
    double? awayM,
    String? toward,
    required bool towardStart,
    bool gpsOff = false,
    bool ring = false,
  }) async {
    final m = guideMessage(signal,
        awayM: awayM,
        toward: toward,
        towardStart: towardStart,
        gpsOff: gpsOff);
    if (ring && m != null) {
      return _channel.invokeMethod('ring',
          {'title': m.$1, 'text': m.$2, 'buzz': guideBuzz(signal)});
    }
    // Sound and buzz matter most: they must not wait for, or fail with, each
    // other or the message.
    final ms = guideSound(signal);
    final sound = ms == 0
        ? Future<void>.value()
        : _channel.invokeMethod<void>('sound', {'ms': ms});
    final buzz = Vibration.vibrate(pattern: guideBuzz(signal));
    final played = Future.wait([sound, buzz])..ignore();
    try {
      m == null
          ? await clear()
          : await _channel
              .invokeMethod('show', {'title': m.$1, 'text': m.$2});
    } finally {
      await played;
    }
  }

  @override
  Future<void> quiet() => _channel.invokeMethod('quiet');

  @override
  Future<void> clear() => _channel.invokeMethod('clear');
}
