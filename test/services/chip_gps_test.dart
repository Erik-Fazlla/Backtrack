import 'dart:async';

import 'package:backtrack/core/geo.dart';
import 'package:backtrack/services/chip_gps.dart';
import 'package:backtrack/services/guide_alerts.dart';
import 'package:backtrack/services/trail_follower.dart';
import 'package:flutter_test/flutter_test.dart';

class _Alerts implements GuideAlerts {
  final heard = <GuideSignal>[];
  double? awayM;
  @override
  Future<void> tell(GuideSignal signal,
      {double? awayM,
      String? toward,
      required bool towardStart,
      bool gpsOff = false,
      bool ring = false}) async {
    heard.add(signal);
    this.awayM = awayM;
  }

  @override
  Future<void> quiet() async {}
  @override
  set onNoticed(void Function(String how) f) {}
  @override
  Future<void> clear() async {}
}

void main() {
  final t0 = DateTime.utc(2026, 12, 31);
  const mLat = 1 / 111195.0;
  const mLon = 1 / (111195.0 * 0.7880107536067219);
  TrackPoint at(double n, double e, [int s = 0]) => TrackPoint(
      lat: 38 + n * mLat,
      lon: 23.7 + e * mLon,
      accuracyM: 4,
      time: t0.add(Duration(seconds: s)));
  final trail = [for (var n = 0; n <= 300; n += 10) at(n.toDouble(), 0, n)];

  /// Walks [real] metres off the trail; the blended position says [blended].
  /// Returns the real distance at each warning.
  Future<(List<(GuideSignal, double)>, _Alerts)> walk(
      double Function(int s) real, double Function(int s) blended,
      {bool chip = true, int seconds = 60, double Function(int s)? chipSays}) async {
    final gps = StreamController<TrackPoint>.broadcast(sync: true);
    final alerts = _Alerts();
    TrackPoint? here;
    final f = TrailFollower(
        positions: () => gps.stream, alerts: alerts, chip: () => here);
    await f.start(trail: trail, title: 'Back to start');
    alerts.heard.clear();
    final out = <(GuideSignal, double)>[];
    for (var s = 0; s <= seconds; s++) {
      here = chip ? at(200, (chipSays ?? real)(s), s) : null;
      final n = alerts.heard.length;
      gps.add(at(200, blended(s), s));
      for (final w in alerts.heard.skip(n)) {
        out.add((w, real(s)));
      }
    }
    await f.stop();
    await gps.close();
    f.dispose();
    return (out, alerts);
  }

  double real(int s) => s * 1.4;
  // The walk of 2026-12-31: up to 20 m behind.
  double behind(int s) => real(s) < 40 ? real(s) / 2 : real(s) - 20;

  test('a blended position that runs behind no longer delays the warning',
      () async {
    final (before, _) = await walk(real, behind, chip: false);
    final (after, _) = await walk(real, behind);
    double first(List<(GuideSignal, double)> l, GuideSignal s) =>
        l.firstWhere((w) => w.$1 == s).$2;
    expect(first(before, GuideSignal.drifting), greaterThan(40));
    expect(first(after, GuideSignal.drifting), lessThan(26));
    expect(first(before, GuideSignal.offTrail), greaterThan(50));
    expect(first(after, GuideSignal.offTrail), lessThan(36));
  });

  test('a chip that strays while you are on the trail gives no warning',
      () async {
    final (heard, _) = await walk((_) => 0, (s) => s.isEven ? 3 : 6,
        chipSays: (_) => 45);
    expect(heard, isEmpty);
  });

  test('back on the trail is said once, not over and over', () async {
    final (heard, _) = await walk(
        (s) => s < 30 ? s * 1.4 : (60 - s) * 1.4,
        (s) => s < 30 ? s * 1.4 : (60 - s) * 1.4,
        chipSays: (_) => 40, seconds: 60);
    expect(heard.where((w) => w.$1 == GuideSignal.backOnTrail), hasLength(1));
  });

  test('without the chip the blended position warns as before', () async {
    final (heard, _) = await walk(real, real, chip: false);
    expect(heard.first.$1, GuideSignal.drifting);
    expect(heard.first.$2, inInclusiveRange(20, 26));
    expect(heard[1].$1, GuideSignal.offTrail);
    expect(heard[1].$2, inInclusiveRange(30, 36));
  });

  group('ChipGps', () {
    late StreamController<Object?> c;
    late DateTime now;
    late ChipGps chip;
    setUp(() {
      c = StreamController<Object?>.broadcast(sync: true);
      now = t0;
      chip = ChipGps(events: () => c.stream, now: () => now)..run(true);
    });
    tearDown(() => c.close());

    Map<String, Object?> fix({double acc = 4, double e = 0}) => {
          'lat': 38.0,
          'lon': 23.7 + e * mLon,
          'acc': acc,
          'spd': 1.2,
          'hdg': 90.0,
          't': now.millisecondsSinceEpoch,
          'steps': 3,
        };

    test('has a say only while fresh and sure', () {
      expect(chip.me, isNull);
      c.add(fix(acc: 30));
      expect(chip.me, isNull);
      c.add(fix());
      expect(chip.me, isNotNull);
      now = now.add(const Duration(seconds: 4));
      expect(chip.me, isNull);
    });

    test('rubbish, an error and stopping do no harm', () {
      c.add('x');
      c.add({'lat': null});
      c.addError(StateError('no chip'));
      c.add(fix());
      expect(chip.me, isNotNull);
      chip.run(false);
      expect(chip.me, isNull);
      expect(c.hasListener, isFalse);
      chip.run(true);
      c.add(fix());
      expect(chip.me, isNotNull);
    });
  });
}
