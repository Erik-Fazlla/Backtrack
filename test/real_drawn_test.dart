// Draws the recorded walks before and after, for the eye. The logs are not in
// git: without them there is nothing to do.
import 'dart:convert';
import 'dart:io';

import 'package:backtrack/core/drawn_once.dart';
import 'package:backtrack/core/geo.dart';
import 'package:backtrack/services/track_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = Directory('test/real_logs');
  final within = double.parse(Platform.environment['WITHIN'] ?? '$sameWayM');
  final out = Platform.environment['DRAWN'];
  test(
    'recorded walks, drawn once',
    () async {
      final result = <Object>[];
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        final name = f.uri.pathSegments.last;
        if (!name.startsWith('session_')) continue;
        final tmp = Directory.systemTemp.createTempSync('bt_drawn');
        f.copySync('${tmp.path}/$name');
        final s = (await TrackStore(tmp).loadLatest())!;
        tmp.deleteSync(recursive: true);
        if (s.points.length < 2) continue;
        final watch = Stopwatch()..start();
        final lines = drawnOnce(s.points, s.legs, within: within);
        final ms = watch.elapsedMilliseconds;
        final km = trailDistance(s.points);
        final drawn = lines.fold(0.0, (d, l) => d + trailDistance(l.points));
        expect(drawn, lessThanOrEqualTo(km + 60.0 * lines.length));
        result.add({
          'name': name,
          'walked': km,
          'drawn': drawn,
          'ms': ms,
          'raw': [
            for (final p in s.points) [p.lon, p.lat, p.gap ? 1 : 0],
          ],
          'lines': [
            for (final l in lines)
              {
                'back': l.back,
                'p': [
                  for (final p in l.points) [p.lon, p.lat],
                ],
              },
          ],
        });
      }
      if (out != null) File(out).writeAsStringSync(jsonEncode(result));
    },
    skip: root.existsSync() ? false : 'no recorded walks here',
  );
}
