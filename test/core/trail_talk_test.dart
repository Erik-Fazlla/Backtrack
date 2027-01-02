import 'package:backtrack/core/geo.dart';
import 'package:backtrack/core/path_matcher.dart';
import 'package:backtrack/core/trail_cues.dart';
import 'package:backtrack/core/trail_talk.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.utc(2027);
  const mLat = 1 / 111195.0;
  const mLon = 1 / (111195.0 * 0.7880107536067219);
  (double, double) ll(double e, double n) => (38 + n * mLat, 23.7 + e * mLon);
  TrackPoint at(double e, double n, {bool gap = false}) => TrackPoint(
      lat: ll(e, n).$1,
      lon: ll(e, n).$2,
      accuracyM: 4,
      time: t0,
      gap: gap);
  PathLine path(List<(double, double)> p) =>
      PathLine([for (final (e, n) in p) ll(e, n)]);

  // North 200 m, then west (left) 200 m.
  final bend = [at(0, 0), at(0, 200), at(-200, 200)];

  group('where to speak', () {
    test('a turn at a junction, with the right side both ways', () {
      final paths = [
        path([(0, 0), (0, 400)]),
        path([(0, 200), (-200, 200)]),
      ];
      final there = trailCues(bend, paths);
      expect(there.single.say, 'the trail goes left');
      expect(there.single.atM, closeTo(200, 8));
      final back = trailCues(bend.reversed.toList(), paths);
      expect(back.single.say, 'the trail goes right');
    });

    test('a bend without any other way: silent', () {
      expect(
          trailCues(bend, [
            path([(0, 0), (0, 200), (-200, 200)])
          ]),
          isEmpty);
    });

    test('no path on the map: a clear bend is said', () {
      expect(trailCues(bend, const []).single.say, 'the trail goes left');
    });

    test('a normal crossing straight over: silent', () {
      expect(
          trailCues([at(0, 0), at(0, 400)], [
            path([(0, 0), (0, 400)]),
            path([(-100, 200), (100, 200)]),
          ]),
          isEmpty);
    });

    test('a fork names the side, also where the paths are curved', () {
      final other = path([(0, 200), (4, 207), (9, 214), (60, 290)]);
      final main = path([(0, 0), (0, 190), (0, 200), (0, 207), (0, 400)]);
      expect(trailCues([at(0, 0), at(0, 400)], [main, other]).single.say,
          'paths split, keep left');
      final mirrored = path([(0, 200), (-4, 207), (-9, 214), (-60, 290)]);
      expect(trailCues([at(0, 0), at(0, 400)], [main, mirrored]).single.say,
          'paths split, keep right');
      expect(
          trailCues([at(0, 0), at(0, 400)], [main, other, mirrored]).single.say,
          'paths split, go straight on');
    });

    test('a fork only matters where you could take the other path', () {
      final main = path([(0, 0), (0, 400)]);
      final other = path([(0, 200), (60, 290)]);
      final cues = trailCues(
          [at(0, 0), at(0, 400), at(3, 400), at(3, 0)], [main, other]);
      expect(cues.where((c) => c.say.startsWith('paths split')).single.atM,
          closeTo(200, 8));
    });

    test('nothing about a part that was not recorded', () {
      expect(
          trailCues(
              [at(0, 0), at(0, 200), at(-200, 200, gap: true)], const []),
          isEmpty);
    });

    test('words for turns', () {
      expect(turnWords(-40), 'goes slightly left');
      expect(turnWords(90), 'goes right');
      expect(turnWords(-120), 'goes sharp left');
      expect(turnWords(170), 'turns back');
    });
  });

  group('when to speak', () {
    TrailCue cue(double m, String say) =>
        TrailCue(atM: m, angleDeg: 90, say: say, place: at(0, m));
    TalkState on(int s, double walked,
            {double off = 2,
            bool offTrail = false,
            bool alarm = false,
            bool wrong = false,
            bool gap = false,
            bool back = false,
            double? to,
            double? walking}) =>
        TalkState(
            time: t0.add(Duration(seconds: s)),
            walkedM: walked,
            leftM: 2000 - walked,
            offM: off,
            offTrail: offTrail,
            alarmOn: alarm,
            wrongWay: wrong,
            unrecorded: gap,
            canGoBack: back,
            trailIsAtDeg: to,
            walkingDeg: walking);

    test('a turn is said once, early', () {
      final t = TrailTalk([cue(200, 'the trail goes left')]);
      final said = [
        for (var s = 0; s < 250; s++) (s, t.next(on(s, s.toDouble()))),
      ].where((x) => x.$2 != null).toList();
      expect(said.first, (165, 'In 30 metres, the trail goes left.'));
      expect(said.where((x) => x.$2!.contains('left.')).length, 1);
    });

    test('two turns close together are one sentence', () {
      final t = TrailTalk(
          [cue(100, 'the trail goes left'), cue(120, 'the trail goes right')]);
      expect(t.next(on(0, 70)),
          'In 30 metres, the trail goes left, then goes right.');
      expect(t.next(on(10, 90)), isNull);
    });

    test('walked back past a turn: it is said again', () {
      final t = TrailTalk([cue(100, 'the trail goes left')]);
      expect(t.next(on(0, 70)), isNotNull);
      expect(t.next(on(40, 30)), isNull);
      expect(t.next(on(80, 70)), isNotNull);
    });

    test('three quiet minutes of walking: still on the trail', () {
      final t = TrailTalk(const []);
      expect(t.next(on(0, 0)), isNull);
      expect(t.next(on(179, 200)), isNull);
      expect(t.next(on(180, 400)), 'On the trail. 1.6 kilometres left.');
      // A rest: silent.
      expect(t.next(on(600, 405)), isNull);
      // Beside the trail: do not say "on the trail".
      expect(t.next(on(700, 600, off: 25)), isNull);
    });

    test('off the trail: back the way you came, while it gets worse', () {
      final t = TrailTalk(const []);
      t.next(on(0, 100));
      expect(t.next(on(1, 100, off: 21, offTrail: true, back: true)), isNull,
          reason: 'the warning sounds first');
      expect(t.next(on(3, 100, off: 22, offTrail: true, back: true)),
          'You left the trail. It is 20 metres away. Go back the way you came.');
      expect(t.next(on(10, 100, off: 30, offTrail: true, back: true)), isNull);
      expect(
          t.next(on(24, 100, off: 40, offTrail: true, back: true)),
          'You are getting further from the trail. It is 40 metres away. '
          'Go back the way you came.');
      expect(
          t.next(on(45, 100,
              off: 26, offTrail: true, to: 90, walking: 80, back: true)),
          'Getting closer. The trail is 25 metres ahead.');
      expect(
          t.next(on(66, 100, off: 25, offTrail: true, to: 90, walking: 180)),
          'You are still off the trail. It is 25 metres to your left.');
      expect(t.next(on(70, 100)), 'Back on the trail.');
    });

    test('silent under a ringing alarm, and about turns while off', () {
      final t = TrailTalk([cue(120, 'the trail goes left')]);
      t.next(on(0, 50));
      for (var s = 1; s < 60; s++) {
        expect(t.next(on(s, 100, off: 40, offTrail: true, alarm: true)),
            isNull);
      }
      expect(t.next(on(60, 100, off: 40, offTrail: true)),
          startsWith('You left the trail'));
    });

    test('wrong way comes after its alarm', () {
      final t = TrailTalk(const []);
      t.next(on(0, 100));
      expect(t.next(on(1, 60, wrong: true, alarm: true)), isNull);
      expect(t.next(on(9, 60, wrong: true)),
          'Wrong way. You are walking away from the start.');
      expect(t.next(on(12, 60, wrong: true)), isNull);
    });

    test('a part that was not recorded is said once', () {
      final t = TrailTalk(const []);
      expect(t.next(on(0, 10, gap: true)), isNull);
      expect(t.next(on(3, 12, gap: true)),
          'This part was not recorded. Choose a safe way.');
      expect(t.next(on(9, 20, gap: true)), isNull);
    });
  });
}
