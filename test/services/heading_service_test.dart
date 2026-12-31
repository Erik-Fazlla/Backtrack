import 'dart:async';

import 'package:backtrack/services/heading_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lying still: a jittering accuracy does not redraw the screen', () {
    final c = StreamController<(double?, double?)>(sync: true);
    final h = HeadingService(source: () => c.stream);
    var redraws = 0;
    h
      ..addListener(() => redraws++)
      ..start();
    for (var i = 0; i < 200; i++) {
      c.add((90 + (i % 2) * 0.4, 18 + (i % 7) * 0.3));
    }
    expect(redraws, 1);
    expect(h.heading, closeTo(90, 1));
    h.dispose();
    c.close();
  });

  test('turning: redraws, but not for every reading', () async {
    final c = StreamController<(double?, double?)>(sync: true);
    final h = HeadingService(source: () => c.stream);
    var redraws = 0;
    h
      ..addListener(() => redraws++)
      ..start();
    for (var i = 0; i < 50; i++) {
      c.add((i * 4.0, 15));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(redraws, inInclusiveRange(2, 12));
    h.dispose();
    await c.close();
  });

  test('disturbed: the map stops trusting it, then trusts it again', () {
    final c = StreamController<(double?, double?)>(sync: true);
    final h = HeadingService(source: () => c.stream)..start();
    c.add((90, 15));
    expect(h.trustedHeading, 90);
    for (var i = 0; i < 12; i++) {
      c.add((90, 90));
    }
    expect(h.trustedHeading, isNull);
    for (var i = 0; i < 12; i++) {
      c.add((90, 15));
    }
    expect(h.trustedHeading, isNotNull);
    h.dispose();
    c.close();
  });
}
