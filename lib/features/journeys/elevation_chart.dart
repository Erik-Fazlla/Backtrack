import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/elevation.dart';

/// Distance (km) vs altitude (m). Shows the climbs and descents of a trail.
class ElevationChart extends StatelessWidget {
  const ElevationChart({
    super.key,
    required this.profile,
    required this.color,
    this.parts = const [],
  });

  /// Where each part of the walk begins (metres) and its colour, in order.
  /// Empty: all of it in [color].
  final List<(double, Color)> parts;
  final List<ProfilePoint> profile;
  final Color color;

  /// The profile cut into its parts. Neighbours share a point: no gaps.
  @visibleForTesting
  static List<(Color, List<ProfilePoint>)> split(
      List<ProfilePoint> profile, List<(double, Color)> parts, Color color) {
    if (parts.length < 2) return [(color, profile)];
    final out = <(Color, List<ProfilePoint>)>[];
    var i = 0;
    for (var k = 0; k < parts.length; k++) {
      final end = k + 1 < parts.length ? parts[k + 1].$1 : double.infinity;
      final from = i;
      while (i < profile.length - 1 && profile[i].distanceM < end) {
        i++;
      }
      if (i > from) out.add((parts[k].$2, profile.sublist(from, i + 1)));
    }
    return out;
  }

  /// The next round number: 1, 2 or 5 and its tens.
  static double _roundStep(double v) {
    var ten = 0.1;
    while (ten * 10 <= v) {
      ten *= 10;
    }
    for (final n in [1, 2, 5]) {
      if (ten * n >= v) return ten * n;
    }
    return ten * 10;
  }

  @override
  Widget build(BuildContext context) {
    if (profile.length < 2) {
      return const SizedBox(
        height: 80,
        child: Center(child: Text('No altitude data for this journey.')),
      );
    }
    final t = Theme.of(context).textTheme;
    var minA = profile.first.altitudeM, maxA = minA;
    for (final p in profile) {
      if (p.altitudeM < minA) minA = p.altitudeM;
      if (p.altitudeM > maxA) maxA = p.altitudeM;
    }
    // Keep at least 20 m of vertical range so flat walks look flat.
    final pad = ((20 - (maxA - minA)) / 2).clamp(2, 20).toDouble();
    final km = profile.last.distanceM >= 1000;
    final long = km ? profile.last.distanceM / 1000 : profile.last.distanceM;
    final step = _roundStep(long / 4);
    return SizedBox(
      height: 170,
      child: LineChart(
        LineChartData(
          minY: minA - pad,
          maxY: maxA + pad,
          gridData: const FlGridData(drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${s.y.toStringAsFixed(0)} m\n'
                    '${km ? '${s.x.toStringAsFixed(2)} km' : '${s.x.toStringAsFixed(0)} m'}',
                    t.labelMedium!.copyWith(color: Colors.white),
                  ),
              ],
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 40,
                getTitlesWidget: (v, meta) =>
                    Text('${v.toStringAsFixed(0)} m', style: t.labelSmall),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 28,
                // About four labels: more run into each other.
                interval: step,
                maxIncluded: false,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(
                      km
                          ? '${v.toStringAsFixed(1)} km'
                          : '${v.toStringAsFixed(0)} m',
                      style: t.labelSmall),
                ),
              ),
            ),
          ),
          lineBarsData: [
            for (final (color, part) in split(profile, parts, color))
            LineChartBarData(
              spots: [
                for (final p in part)
                  FlSpot(km ? p.distanceM / 1000 : p.distanceM, p.altitudeM),
              ],
              isCurved: true,
              color: color,
              barWidth: 3,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                color: color.withValues(alpha: 0.18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
