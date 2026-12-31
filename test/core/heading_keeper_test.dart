import 'package:backtrack/core/heading_keeper.dart';
import 'package:backtrack/core/trail_guide.dart' show relativeAngle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  Duration s(num v) => Duration(milliseconds: (v * 1000).round());
  // The gyroscope's zero is 100 degrees away from north here.
  double turn(double facing) => (facing - 100) % 360;
  void near(double? got, double want, [double by = 5]) =>
      expect(relativeAngle(got!, want).abs(), lessThan(by));

  test('iron nearby: the gyroscope keeps north, also while you turn', () {
    final k = HeadingKeeper();
    for (var i = 0; i < 25; i++) {
      k.add(90, 15, turn(90), s(i * .04));
    }
    // Disturbed: the compass says anything, you turn round to 270.
    for (var i = 0; i <= 90; i++) {
      final f = 90 + i * 2.0;
      final (d, e) = k.add(20, 90, turn(f), s(1 + i * .04));
      near(d, f);
      expect(e, lessThan(30));
    }
  });

  test('gets less sure by the minute, then gives up', () {
    final k = HeadingKeeper()..add(90, 15, turn(90), s(0));
    expect(k.add(20, 90, turn(90), s(60)).$2, closeTo(25, 1));
    expect(k.add(20, 90, turn(90), s(180)).$2, closeTo(45, 1));
    expect(k.add(20, 90, turn(90), s(600)), (20, 90));
  });

  test('disturbed from the start: learns north from the way you walk', () {
    final k = HeadingKeeper();
    expect(k.add(20, 90, turn(200), s(0)), (20, 90));
    k.walking(200, s(1));
    final (d, e) = k.add(20, 90, turn(240), s(2)); // stopped, turned
    near(d, 240);
    expect(e, lessThan(30));
  });

  test('a compass that calls itself good but fights the walk loses', () {
    final k = HeadingKeeper();
    for (var i = 0; i < 10; i++) {
      k
        ..add(110, 15, turn(200), s(i))
        ..walking(200, s(i));
    }
    expect(k.suspect, isTrue);
    near(k.add(110, 15, turn(200), s(10)).$1, 200);
  });

  test('a short jump is ignored, a lasting correction accepted', () {
    final k = HeadingKeeper()..add(90, 15, turn(90), s(0));
    near(k.add(170, 15, turn(90), s(1)).$1, 90);
    near(k.add(170, 15, turn(90), s(2)).$1, 90);
    near(k.add(170, 15, turn(90), s(3.5)).$1, 170);
  });

  test('phone without a gyroscope: plain compass', () {
    expect(HeadingKeeper().add(90, 15, null, s(0)), (90, 15));
  });
}
