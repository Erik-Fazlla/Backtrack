import 'package:backtrack/core/facing.dart';
import 'package:backtrack/core/geo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('good compass wins; disturbed one gives way; nothing sure: nothing', () {
    expect(facing(compassDeg: 90, compassErrorDeg: 15, walkingDeg: 180),
        (deg: 90.0, from: FacingFrom.compass));
    expect(facing(compassDeg: 90, compassErrorDeg: 90, walkingDeg: 180),
        (deg: 180.0, from: FacingFrom.walking));
    expect(facing(compassDeg: 90, compassErrorDeg: 45),
        (deg: 90.0, from: FacingFrom.roughCompass));
    expect(facing(compassDeg: 90, compassErrorDeg: 90), isNull);
    expect(facing(compassErrorDeg: 15), isNull);
  });

  test('walking direction only while really walking', () {
    final t0 = DateTime.utc(2026);
    TrackPoint p(int s, double v, double h, [double? err]) => TrackPoint(
        lat: 38,
        lon: 23,
        accuracyM: 4,
        time: t0.add(Duration(seconds: s)),
        speedMps: v,
        headingDeg: h,
        headingErrorDeg: err);
    DateTime at(int s) => t0.add(Duration(seconds: s));
    final w = WalkingDirection();
    for (var s = 0; s < 5; s++) {
      w.add(p(s, 0.3, 100));
    }
    expect(w.at(at(4)), isNull);
    w
      ..add(p(5, 1.2, 100, 80)) // the phone says it is guessing
      ..add(p(6, 1.2, 0)) // no direction
      ..add(p(7, 1.2, 100, 10))
      ..add(p(8, 1.2, 104, 10));
    expect(w.at(at(8)), isNull);
    w.add(p(9, 1.2, 102, 10));
    expect(w.at(at(9)), closeTo(102, 1));
    expect(w.at(at(15)), isNull); // stood still since
  });

  test('compass that keeps disagreeing with the way you walk is suspect', () {
    final c = CompassCheck();
    for (var i = 0; i < 4; i++) {
      c.add(compassDeg: 90, walkingDeg: 350);
    }
    expect(c.suspect, isFalse); // looked aside for a moment
    c.add(compassDeg: 90, walkingDeg: null);
    c.add(compassDeg: 90, walkingDeg: 350);
    expect(c.suspect, isTrue);
    for (var i = 0; i < 3; i++) {
      c.add(compassDeg: 5, walkingDeg: 350);
    }
    expect(c.suspect, isFalse);
  });
}
