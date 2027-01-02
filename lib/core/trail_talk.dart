import 'dart:math' as math;

import 'trail_cues.dart';
import 'trail_guide.dart' show relativeAngle;

/// What the walker is doing now, as far as speaking about it goes.
class TalkState {
  const TalkState({
    required this.time,
    required this.walkedM,
    required this.leftM,
    required this.offM,
    this.offTrail = false,
    this.wrongWay = false,
    this.unrecorded = false,
    this.alarmOn = false,
    this.canGoBack = false,
    this.trailIsAtDeg,
    this.walkingDeg,
  });

  final DateTime time;

  /// Metres along the way, from where it begins.
  final double walkedM;
  final double leftM;

  /// Distance to the trail.
  final double offM;
  final bool offTrail, wrongWay, unrecorded;

  /// The alarm is ringing: nobody would understand a voice under it.
  final bool alarmOn;

  /// The steps since leaving the trail are known.
  final bool canGoBack;
  final double? trailIsAtDeg, walkingDeg;
}

/// Decides what to say, and mostly to say nothing.
class TrailTalk {
  TrailTalk(this.cues, {this.towardStart = true});

  final List<TrailCue> cues;
  final bool towardStart;

  /// Early, because the GPS runs up to 20 m late.
  static const aheadM = 35.0;

  /// Silence could also mean that the app stopped.
  static const quietFor = Duration(minutes: 3);
  static const _offEvery = Duration(seconds: 20);

  /// Let the warning's own sound end first.
  static const _afterSound = Duration(seconds: 2);

  final _told = <TrailCue>{};
  DateTime? _spoke;
  double _spokeAtM = 0;
  DateTime? _offSince, _offTold;
  double _offToldM = 0;
  DateTime? _wrongSince, _wrongTold;
  DateTime? _gapSince;
  bool _gapTold = false;

  String? next(TalkState s) {
    _spoke ??= s.time;
    final text = _next(s);
    if (text != null) {
      _spoke = s.time;
      _spokeAtM = s.walkedM;
    }
    return text;
  }

  String? _next(TalkState s) {
    for (final c in cues) {
      final ahead = c.atM - s.walkedM;
      if (ahead < 5) _told.add(c);
      // Walked back past it: it will come again.
      if (ahead > aheadM + 20) _told.remove(c);
    }
    if (s.offTrail) return _off(s);
    if (_offSince != null) {
      final told = _offTold != null;
      _offSince = _offTold = null;
      if (told && !s.alarmOn) return 'Back on the trail.';
    }
    if (s.wrongWay) return _wrong(s);
    _wrongSince = _wrongTold = null;
    if (s.alarmOn) return null;
    if (s.unrecorded) return _gap(s);
    _gapSince = null;
    _gapTold = false;
    return _turn(s) ?? _stillThere(s);
  }

  String? _off(TalkState s) {
    _offSince ??= s.time;
    if (s.alarmOn || s.time.difference(_offSince!) < _afterSound) return null;
    final last = _offTold;
    if (last != null && s.time.difference(last) < _offEvery) return null;
    final change = s.offM - _offToldM;
    _offTold = s.time;
    _offToldM = s.offM;
    final far = _metres(s.offM, to: 5);
    if (last == null) {
      return 'You left the trail. It is $far away.'
          '${s.canGoBack ? ' Go back the way you came.' : ''}';
    }
    if (change >= 5) {
      return 'You are getting further from the trail. It is $far away.'
          '${s.canGoBack ? ' Go back the way you came.' : ''}';
    }
    final side = _side(s);
    if (change <= -5) return 'Getting closer. The trail is $far $side.';
    return 'You are still off the trail. It is $far $side.';
  }

  /// Simple words, not a clock: in the recorded walks the trail was ahead or
  /// behind, or the walking direction was not known.
  String _side(TalkState s) {
    final to = s.trailIsAtDeg, walking = s.walkingDeg;
    if (to == null || walking == null) return 'away';
    final d = relativeAngle(to, walking);
    return switch (d.abs()) {
      < 35 => 'ahead',
      > 145 => 'behind you',
      _ => d < 0 ? 'to your left' : 'to your right',
    };
  }

  String? _wrong(TalkState s) {
    _wrongSince ??= s.time;
    final last = _wrongTold;
    if (s.alarmOn ||
        s.time.difference(_wrongSince!) < _afterSound ||
        (last != null && s.time.difference(last) < _offEvery * 2)) {
      return null;
    }
    _wrongTold = s.time;
    return 'Wrong way. You are walking away from the '
        '${towardStart ? 'start' : 'end'}.';
  }

  String? _gap(TalkState s) {
    _gapSince ??= s.time;
    if (_gapTold || s.time.difference(_gapSince!) < _afterSound) return null;
    _gapTold = true;
    return 'This part was not recorded. Choose a safe way.';
  }

  String? _turn(TalkState s) {
    TrailCue? cue;
    for (final c in cues) {
      final ahead = c.atM - s.walkedM;
      if (!_told.contains(c) && ahead <= aheadM) {
        cue = c;
        break;
      }
    }
    if (cue == null) return null;
    _told.add(cue);
    var then = '';
    for (final c in cues) {
      if (c.atM > cue.atM && c.atM - cue.atM < 30 && !_told.contains(c)) {
        _told.add(c);
        then = ', then ${c.say.replaceFirst('the trail ', '')}';
        break;
      }
    }
    final ahead = cue.atM - s.walkedM;
    return ahead < 12
        ? '${cue.say[0].toUpperCase()}${cue.say.substring(1)} here$then.'
        // Rounded down: the GPS is late, so it is never further than it says.
        : 'In ${ahead ~/ 10 * 10} metres, ${cue.say}$then.';
  }

  String? _stillThere(TalkState s) {
    // Resting: nothing to say. Beside the trail: not the moment. Almost
    // there: the next sentence is the arrival.
    if (s.time.difference(_spoke!) < quietFor ||
        (s.walkedM - _spokeAtM).abs() < 50 ||
        s.leftM < 60 ||
        s.offM > 20) {
      return null;
    }
    return 'On the trail. ${distanceWords(s.leftM)} left.';
  }

  static String _metres(double m, {required int to}) =>
      '${math.max(to, (m / to).round() * to)} metres';
}

String distanceWords(double m) => m >= 1000
    ? '${(m / 1000).toStringAsFixed(1)} kilometres'
    : '${math.max(10, (m / 10).round() * 10)} metres';
