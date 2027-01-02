import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/jump_check.dart';
import 'package:flutter_test/flutter_test.dart';

/// [n] metres north and [e] east of a fixed spot, [sec] seconds in.
TrackPoint p(int sec, double n, double e,
        {double? v = 0, double h = 0, double acc = 3}) =>
    TrackPoint(
      lat: 38 + n / 111195,
      lon: 23.7 + e / (111195 * 0.788),
      accuracyM: acc,
      speedMps: v,
      headingDeg: h,
      time: DateTime.utc(2027).add(Duration(seconds: sec)),
    );

void main() {
  test('walking passes straight through', () {
    final j = JumpCheck();
    for (var s = 0; s < 60; s++) {
      expect(j.add(p(s, s * 1.3, 0, v: 1.3, h: 1)), hasLength(1));
    }
    expect(j.holding, isFalse);
  });

  test('a stray while standing is left out when the GPS comes back', () {
    final j = JumpCheck()..add(p(0, 0, 0));
    for (var s = 1; s <= 25; s++) {
      expect(j.add(p(s, 20, 5)), isEmpty);
    }
    final me = j.expected!;
    expect(distanceBetween(me, p(0, 0, 0)), lessThan(0.1));
    expect(me.accuracyM, greaterThan(20), reason: 'must not claim 3 m');
    final back = p(26, 1, 0);
    expect(j.add(back), [back]);
    expect(j.holding, isFalse);
    expect(j.expected, isNull);
  });

  test('a stray while walking ends where the walk has got to', () {
    final j = JumpCheck()..add(p(0, 0, 0, v: 1.2, h: 360));
    for (var s = 1; s <= 6; s++) {
      expect(j.add(p(s, s * 1.2, 18, v: 1.2, h: 360)), isEmpty);
    }
    expect(j.add(p(7, 8.4, 0, v: 1.2, h: 360)), hasLength(1));
  });

  test('back within walking distance counts, whatever the direction says', () {
    final j = JumpCheck()..add(p(0, 0, 0));
    for (var s = 1; s <= 20; s++) {
      expect(j.add(p(s, 25, 0)), isEmpty);
    }
    // Setting off east, while the phone says south.
    for (var s = 21; s <= 27; s++) {
      j.add(p(s, 25.0 - 3 * (s - 20), s - 20.0, v: 1, h: 180));
    }
    expect(j.holding, isFalse);
  });

  test('a walk is never cut by more than 20 m', () {
    final j = JumpCheck()..add(p(0, 0, 0));
    final out = <TrackPoint>[];
    // Lands 30 m off and walks on from there.
    for (var s = 1; s <= 40; s++) {
      out.addAll(j.add(p(s, 30.0 + s, 0, v: 1, h: 90)));
    }
    expect(out, hasLength(40));
  });

  test('if it stays, nothing is lost: all comes back in order', () {
    final j = JumpCheck()..add(p(0, 0, 0));
    final out = <TrackPoint>[];
    for (var s = 1; s <= 60; s++) {
      out.addAll(j.add(p(s, 30, s / 10)));
    }
    expect(out.map((q) => q.time.second + 60 * q.time.minute),
        [for (var s = 1; s <= 60; s++) s]);
  });

  test('never holds longer than 51 seconds', () {
    final j = JumpCheck()..add(p(0, 0, 0));
    var s = 1;
    while (j.add(p(s, 20, 0)).isEmpty) {
      s++;
    }
    expect(s, lessThanOrEqualTo(51));
  });

  test('a silence of the GPS ends it and loses nothing', () {
    final j = JumpCheck()
      ..add(p(0, 0, 0))
      ..add(p(1, 20, 0));
    expect(j.holding, isTrue);
    expect(j.add(p(9, 25, 0)), hasLength(2));
    expect(j.add(p(60, 300, 0)), hasLength(1), reason: 'long gap is no jump');
  });

  test('a fast ride is no jump, and without a speed nothing is judged', () {
    final j = JumpCheck()..add(p(0, 0, 0, v: 12, h: 1));
    expect(j.add(p(1, 12, 0, v: 12, h: 1)), hasLength(1));
    final k = JumpCheck()..add(p(0, 0, 0, v: null));
    expect(k.add(p(1, 30, 0, v: null)), hasLength(1));
  });

  test('flush hands over what was held', () {
    final j = JumpCheck()
      ..add(p(0, 0, 0))
      ..add(p(1, 20, 0))
      ..add(p(2, 20, 0));
    expect(j.flush(), hasLength(2));
    expect(j.flush(), isEmpty);
  });
}
