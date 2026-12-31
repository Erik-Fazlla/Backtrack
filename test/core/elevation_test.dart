import 'dart:math' as math;

import 'package:backtrack/core/elevation.dart';
import 'package:backtrack/core/geo.dart';
import 'package:flutter_test/flutter_test.dart';

const m = 1 / 111195.0; // one metre of latitude

/// Walk north 1 m per point with the given altitudes.
List<TrackPoint> walk(List<double?> alts) => [
      for (var i = 0; i < alts.length; i++)
        TrackPoint(
          lat: 38 + i * m,
          lon: 23.7,
          accuracyM: 3,
          altitudeM: alts[i],
          time: DateTime.utc(2026).add(Duration(seconds: i)),
        ),
    ];

void main() {
  test('a cable car that was not recorded is not climbed', () {
    TrackPoint at(int i, double alt) => TrackPoint(
        lat: 38 + i * 10 / 111195,
        lon: 23,
        accuracyM: 4,
        altitudeM: alt,
        time: DateTime.utc(2026).add(Duration(seconds: i * 8)));
    final s = elevationStats([
      for (var i = 0; i < 40; i++) at(i, 100),
      at(240, 900).afterGap(),
      for (var i = 241; i < 280; i++) at(i, 900),
    ]);
    expect((s.gainM, s.lossM), (0, 0));
    expect(s.maxM, closeTo(900, 1));
    expect(s.minM, closeTo(100, 1));
  });

  group('elevationStats', () {
    test('no altitude data -> zeros, nulls', () {
      final s = elevationStats(walk([null, null, null]));
      expect(s.gainM, 0);
      expect(s.lossM, 0);
      expect(s.maxM, isNull);
      expect(s.minM, isNull);
    });

    test('steady climb of 50 m then descent of 20 m', () {
      final alts = [
        for (var i = 0; i <= 500; i++) 100 + i * 0.1, // +50 m over 500 m
        for (var i = 1; i <= 200; i++) 150 - i * 0.1, // -20 m over 200 m
      ];
      final s = elevationStats(walk(alts));
      expect(s.gainM, closeTo(50, 3));
      expect(s.lossM, closeTo(20, 3));
      // A knife-edge top is rounded by a metre or two; real tops are not.
      expect(s.maxM, closeTo(150, 2));
      expect(s.minM, closeTo(100, 1));
    });

    test('GPS altitude noise on flat ground is not counted as climbing', () {
      // ±2.5 m zig-zag every point on a flat 600 m walk.
      final alts = [for (var i = 0; i < 600; i++) 200 + (i.isEven ? 2.5 : -2.5)];
      final s = elevationStats(walk(alts));
      expect(s.gainM, lessThan(4));
      expect(s.lossM, lessThan(4));
    });

    test('a GPS altitude glitch is not a hill (real case: +100 m)', () {
      // Flat walk; for 30 m of it the phone reports 70-104 m too high.
      final alts = [
        for (var i = 0; i < 600; i++)
          169 + (i >= 300 && i < 330 ? 104 - (i - 300) * 1.1 : 0.0),
      ];
      final s = elevationStats(walk(alts));
      expect(s.gainM, 0);
      expect(s.lossM, 0);
      expect(s.maxM, closeTo(169, 1));
      expect(currentAltitude(walk(alts.sublist(0, 320))), closeTo(169, 1));
    });

    test('steep mountain slope is kept: 30 % up 300 m, then down', () {
      final alts = [
        for (var i = 0; i <= 1000; i++) 100 + i * 0.3,
        for (var i = 1; i <= 1000; i++) 400 - i * 0.3,
      ];
      final s = elevationStats(walk(alts));
      expect(s.gainM, closeTo(300, 10));
      expect(s.lossM, closeTo(300, 10));
      expect(s.maxM, closeTo(400, 10));
    });

    test('rolling 20 m hills count in full', () {
      final alts = [
        for (var i = 0; i <= 5000; i++)
          110 - 10 * math.cos(i / 500 * 2 * math.pi),
      ];
      final s = elevationStats(walk(alts));
      expect(s.gainM, closeTo(200, 10));
      expect(s.lossM, closeTo(200, 10));
    });

    test('slow GPS wander of +-2 m on flat ground is not climbing', () {
      final alts = [
        for (var i = 0; i < 3000; i++) 100 + 2 * math.sin(i / 150),
      ];
      final s = elevationStats(walk(alts));
      expect(s.gainM, 0);
      expect(s.lossM, 0);
    });

    test('gaps in altitude are skipped', () {
      final alts = [
        for (var i = 0; i <= 300; i++) i % 10 == 0 ? null : 100 + i * 0.1,
      ];
      final s = elevationStats(walk(alts));
      expect(s.gainM, closeTo(30, 3));
    });
  });

  group('elevationProfile', () {
    test('distance along the trail vs altitude, downsampled', () {
      final alts = [for (var i = 0; i <= 1000; i++) 100 + i * 0.05];
      final prof = elevationProfile(walk(alts), maxSamples: 50);
      expect(prof.length, lessThanOrEqualTo(51));
      expect(prof.first.distanceM, 0);
      expect(prof.last.distanceM, closeTo(1000, 2));
      expect(prof.last.altitudeM, closeTo(150, 2));
    });

    test('empty when no altitudes', () {
      expect(elevationProfile(walk([null, null])), isEmpty);
    });
  });

  group('currentGrade', () {
    test('uphill 10 % over the last 50 m', () {
      final alts = [for (var i = 0; i <= 100; i++) 100 + i * 0.1];
      final g = currentGrade(walk(alts));
      expect(g, isNotNull);
      expect(g!, closeTo(10, 1.5));
      expect(gradeLabel(g), Slope.uphill);
    });

    test('downhill and flat labels', () {
      expect(gradeLabel(-6), Slope.downhill);
      expect(gradeLabel(1.5), Slope.flat);
      expect(gradeLabel(-2.9), Slope.flat);
    });

    test('null until 20 m walked or without altitude', () {
      expect(currentGrade(walk([100, 101, 102])), isNull);
      expect(currentGrade(walk(List.filled(100, null))), isNull);
    });
  });

  group('ground heights', () {
    // 2 km walk, a point every 5 m.
    List<TrackPoint> walk(double Function(double m) gps) => [
          for (var i = 0; i <= 400; i++)
            TrackPoint(
              lat: 38 + i * 5 / 111195,
              lon: 23,
              accuracyM: 5,
              altitudeM: gps(i * 5.0),
              time: DateTime.utc(2026).add(Duration(seconds: i * 4)),
            ),
        ];
    List<double> ground(double Function(double m) g) =>
        [for (var i = 0; i <= 400; i++) g(i * 5.0)];

    test('GPS wander on flat ground is no longer climb', () {
      final pts = walk((m) => 100 + 9 * math.sin(m / 120));
      expect(elevationStats(pts).gainM, greaterThan(30));
      final e = elevationStats(groundCorrected(pts, ground((_) => 100)));
      expect(e.gainM, 0);
      expect(e.maxM, closeTo(100, 0.1));
    });

    test('a real hill counts in full', () {
      double hill(double m) => 100 + 150 * math.sin(m / 2000 * math.pi);
      final e = elevationStats(groundCorrected(
          walk((m) => hill(m) + 6 * math.sin(m / 90)), ground(hill)));
      expect(e.gainM, closeTo(150, 4));
      expect(e.lossM, closeTo(150, 4));
    });

    test('a summit the height file cuts off keeps most of its height', () {
      double real(double m) => 2700 + 200 * (1 - (m - 1000).abs() / 1000);
      final e = elevationStats(groundCorrected(
          walk(real), ground((m) => math.min(real(m), 2800))));
      expect(e.maxM, closeTo(2885, 8));
    });

    test('no height data: the trail is left alone', () {
      final pts = walk((_) => 50);
      expect(groundCorrected(pts, List.filled(pts.length, null)), same(pts));
    });

    test('points without GPS altitude get the ground height', () {
      final pts = [
        for (final p in walk((_) => 0))
          TrackPoint(lat: p.lat, lon: p.lon, accuracyM: 5, time: p.time)
      ];
      final e = elevationStats(groundCorrected(pts, ground((_) => 320)));
      expect(e.maxM, closeTo(320, 0.1));
    });
  });
}
