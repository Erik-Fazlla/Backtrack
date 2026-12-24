import 'package:backtrack/features/journeys/journey_picker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a tap highlights; a tap on empty map clears', () {
    final p = JourneyPicker()..tapped([4]);
    expect((p.selected, p.position, p.count), (4, 1, 1));
    p.tapped([]);
    expect((p.selected, p.position, p.count), (null, 0, 0));
  });

  test('overlapping journeys: arrows and repeated taps step through', () {
    final p = JourneyPicker()..tapped([2, 9, 2, 5]);
    expect((p.selected, p.count), (9, 3));
    p.next();
    expect(p.selected, 5);
    p.tapped([5, 9, 2]);
    expect(p.selected, 2);
    p.next();
    expect(p.selected, 9, reason: 'wraps round');
    p.previous();
    expect(p.selected, 2);
  });

  test('tapping one journey twice keeps it highlighted', () {
    final p = JourneyPicker()
      ..tapped([3])
      ..tapped([3]);
    expect(p.selected, 3);
  });

  test('a deleted or filtered journey is dropped', () {
    final p = JourneyPicker()
      ..tapped([1, 2, 3])
      ..next();
    p.keepOnly({2, 1});
    expect((p.selected, p.count), (2, 2));
    p.keepOnly({1});
    expect(p.selected, 1);
    p.keepOnly({});
    expect(p.selected, isNull);
    p.next();
    expect(p.selected, isNull);
  });
}
