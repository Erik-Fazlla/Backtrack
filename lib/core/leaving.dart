import 'geo.dart';
import 'trail_alarm.dart';

/// Are you walking straight away from the trail?
///
/// Beside a street the line itself may be 30 m off (see StreetLock), and
/// distance alone cannot tell that from a wrong turn. Direction can: in the
/// five departures recorded up to 2027-01-02 at least 91 % of the last 20 m
/// walked led away from the trail when 20 m was passed. Along a trail that had
/// strayed it was never more than 74 %.
class Leaving {
  static const _overM = 20.0;
  static const _share = 0.85;
  static const _maxAge = Duration(seconds: 40);

  final _past = <(TrackPoint, double)>[];
  bool _leaving = false;

  /// True from then on until you are back at the trail: stopping or turning
  /// out there does not make it an error of the line.
  ///
  /// [warnM]: the distance the alarm goes by, when that runs ahead of [offM].
  bool add(TrackPoint me, double offM, {double? warnM}) {
    _past.removeWhere((p) => me.time.difference(p.$1.time) > _maxAge);
    if (offM <= TrailAlarm.clearM) _leaving = false;
    if (!_leaving && (warnM ?? offM) > TrailAlarm.driftM) {
      for (final (at, off) in _past.reversed) {
        final walked = distanceBetween(at, me);
        if (walked < _overM) continue;
        _leaving = offM - off >= _share * walked;
        break;
      }
    }
    _past.add((me, offM));
    return _leaving;
  }
}
