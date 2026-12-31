import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/trail_guide.dart' show relativeAngle;
import 'package:flutter_test/flutter_test.dart';

/// Walk of 2026-12-31, evening: the arrow was often missing. The limits in
/// PhoneDirection.kt come from this. The log stays on this PC.
void main() {
  final f = File(
      'test/real_logs/phone_20261231b/sessions/follow_20261231_153656.jsonl');
  test('real walk: more compass readings kept, and still right', () {
    var all = 0, before = 0, now = 0;
    final apart = <double>[];
    for (final l in f.readAsLinesSync()) {
      final o = jsonDecode(l) as Map;
      final d = o['dir'] as Map?;
      if (d == null || d['uTHere'] == null || d['google'] == null) continue;
      double v(String k) => (d[k] as num).toDouble();
      all++;
      if (d['bent'] == false) before++;
      final ok = (v('uT') / v('uTHere') - 1).abs() <= 0.40 &&
          (v('dip') - v('dipHere')).abs() <= 18 &&
          v('apart').abs() <= 25;
      if (!ok) continue;
      now++;
      if (o['walk'] != null && (o['spd'] as num) >= 0.8) {
        apart.add(relativeAngle(v('google'), (o['walk'] as num).toDouble())
            .abs());
      }
    }
    apart.sort();
    // ignore: avoid_print
    print('kept $before -> $now of $all; from the way walked: median '
        '${apart[apart.length ~/ 2].round()}, worst ${apart.last.round()} '
        '(n ${apart.length})');
    expect(now, greaterThan(before));
    expect(apart[apart.length ~/ 2], lessThan(12));
  }, skip: f.existsSync() ? null : 'no local log');
}
