import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/geo.dart';
import '../core/path_matcher.dart';
import '../core/trail_cues.dart';
import '../core/trail_guide.dart';
import '../core/trail_talk.dart';
import 'app_settings.dart';
import 'path_source.dart';
import 'trail_follower.dart';

enum SpeakerState { ready, noVoice, noEngine }

abstract class Speaker {
  Future<SpeakerState> prepare();
  Future<bool> say(String text);
  Future<void> stop();
  Future<void> close();
}

/// Android's own voice, only ever one that is stored on the phone.
class PhoneSpeaker implements Speaker {
  static const _channel = MethodChannel('backtrack/voice');

  @override
  Future<SpeakerState> prepare() async =>
      switch (await _channel.invokeMethod<String>('prepare')) {
        'ready' => SpeakerState.ready,
        'no_voice' => SpeakerState.noVoice,
        _ => SpeakerState.noEngine,
      };

  @override
  Future<bool> say(String text) async =>
      await _channel.invokeMethod<bool>('say', text) ?? false;
  @override
  Future<void> stop() => _channel.invokeMethod('stop');
  @override
  Future<void> close() => _channel.invokeMethod('close');
}

/// Speaks while [follower] guides, for when your hands and eyes are busy.
///
/// It only listens to the guiding. Whatever goes wrong here, the guiding and
/// its alarm go on as if it did not exist.
class TrailVoice extends ChangeNotifier {
  TrailVoice({
    required this.follower,
    required this.settings,
    required this.speaker,
    this.mapPath,
    this.logDir,
    this.findCues = cuesFromMap,
    this.afterStartSound = const Duration(milliseconds: 1800),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    follower.addListener(_changed);
    settings.addListener(_changed);
  }

  final TrailFollower follower;
  final AppSettings settings;
  final Speaker speaker;
  final String? Function()? mapPath;
  final Directory? logDir;
  final Future<List<TrailCue>> Function(
      List<TrackPoint> trail, String? mapPath, bool towardStart) findCues;
  final DateTime Function() _now;

  /// The first sentence waits for the sound guiding starts with.
  final Duration afterStartSound;
  bool _wasSounding = false;

  List<TrackPoint>? _trail;
  bool? _towardStart;
  TrailTalk? _talk;
  TrackPoint? _me;
  int _session = 0;
  String? _problem;

  /// Why nothing will be heard, or null.
  String? get problem => _problem;

  void _changed() {
    final f = follower;
    if (!settings.voice || !f.active) return _end();
    if (!identical(f.trail, _trail) || f.towardStart != _towardStart) {
      _begin();
      return;
    }
    // A warning begins: nothing may cover it.
    if (f.sounding && !_wasSounding) unawaited(_safely(speaker.stop()));
    _wasSounding = f.sounding;
    final me = f.me, pos = f.pos, guide = f.guide, talk = _talk;
    if (talk == null || me == null || pos == null || guide == null) return;
    if (f.gpsLost || identical(me, _me)) return;
    _me = me;
    final left = guide.remainingM(pos, towardStart: f.towardStart);
    final text = talk.next(TalkState(
      time: _now(),
      walkedM: guide.lengthM - left,
      leftM: left,
      offM: pos.offTrailM,
      offTrail: f.offTrail,
      wrongWay: f.wrongWay,
      unrecorded: f.unrecorded,
      alarmOn: f.sounding,
      canGoBack: f.goingBackSteps,
      trailIsAtDeg: bearingDeg(me, guide.pointAtAlong(pos.alongM)),
      walkingDeg: f.walkingDeg,
    ));
    if (text != null) _say(text, left);
  }

  Future<void> _begin() async {
    final session = ++_session;
    final first = !identical(follower.trail, _trail);
    final trail = _trail = follower.trail;
    final toward = _towardStart = follower.towardStart;
    _talk = null;
    _me = null;
    _wasSounding = follower.sounding;
    if (first) _openLog();
    try {
      final state = await speaker.prepare();
      if (session != _session) return;
      _setProblem(switch (state) {
        SpeakerState.ready => null,
        SpeakerState.noVoice =>
          'No English voice on this phone that works without signal.',
        SpeakerState.noEngine => 'This phone could not start its voice.',
      });
      if (state != SpeakerState.ready) return;
      var cues = const <TrailCue>[];
      try {
        cues = await findCues(trail, mapPath?.call(), toward);
      } catch (e) {
        // Without the map there are still the bends.
        debugPrint('[voice] map: $e');
        cues = trailCues(toward ? trail.reversed.toList() : trail, const []);
      }
      if (session != _session) return;
      _write({
        'cues': [
          for (final c in cues) [c.atM.round(), c.say],
        ],
        'towardStart': toward,
      });
      _talk = TrailTalk(cues, towardStart: toward);
      // So you hear now, not at the first turn, whether you can hear it.
      if (first) {
        if (follower.sounding) {
          await Future<void>.delayed(afterStartSound);
          if (session != _session) return;
        }
        _say('Spoken directions are on.', null);
      }
    } catch (e) {
      debugPrint('[voice] $e');
      if (session == _session) {
        _setProblem('This phone could not start its voice.');
      }
    }
  }

  void _end() {
    if (_trail == null) return;
    _session++;
    final spoke = _talk != null;
    _trail = null;
    _towardStart = null;
    _talk = null;
    _me = null;
    _setProblem(null);
    if (spoke && follower.arrived) {
      _say(
          follower.towardStart
              ? 'You are back at the start.'
              : 'You reached the end.',
          0);
      final session = _session;
      // Done speaking by then: let go of the phone's voice.
      Timer(const Duration(seconds: 15), () {
        if (session == _session) unawaited(_safely(speaker.close()));
      });
    } else {
      unawaited(_safely(speaker.close()));
    }
  }

  void _say(String text, double? left) {
    final session = _session;
    final t = _now().toUtc().millisecondsSinceEpoch;
    unawaited(_safely(() async {
      var ok = await speaker.say(text);
      if (!ok &&
          session == _session &&
          await speaker.prepare() == SpeakerState.ready) {
        ok = await speaker.say(text);
      }
      _write({'t': t, 'say': text, 'left': ?left?.round(), if (!ok) 'failed': true});
    }()));
  }

  void _setProblem(String? p) {
    if (p == _problem) return;
    _problem = p;
    notifyListeners();
  }

  Future<void> _safely(Future<void> f) async {
    try {
      await f;
    } catch (e) {
      debugPrint('[voice] $e');
      _write({'error': '$e'});
    }
  }

  File? _log;
  Future<void> _writes = Future.value();

  void _openLog() {
    final dir = logDir;
    if (dir == null) return;
    final t = _now().toUtc().toIso8601String().substring(0, 19);
    _log = File('${dir.path}/voice_'
        '${t.replaceAll(RegExp('[-:]'), '').replaceAll('T', '_')}.jsonl');
  }

  void _write(Map<String, Object?> line) {
    final f = _log;
    if (f == null) return;
    _writes = _writes.then((_) async {
      try {
        await f.writeAsString('${jsonEncode(line)}\n', mode: FileMode.append);
      } catch (e) {
        debugPrint('[voice] log: $e');
      }
    });
  }

  @override
  void dispose() {
    _session++;
    follower.removeListener(_changed);
    settings.removeListener(_changed);
    super.dispose();
  }
}

/// [trailCues] with the paths of the offline map. Off the main thread: a long
/// trail must not freeze the screen.
Future<List<TrailCue>> cuesFromMap(
        List<TrackPoint> trail, String? mapPath, bool towardStart) =>
    Isolate.run(() => _cues(trail, mapPath, towardStart));

Future<List<TrailCue>> _cues(
    List<TrackPoint> trail, String? mapPath, bool towardStart) async {
  final way = towardStart ? _reversed(trail) : trail;
  if (mapPath == null) return trailCues(way, const []);
  final source = await PathSource.open(mapPath);
  try {
    final paths = <PathLine>[];
    final junctions = <Junction>[];
    // Piece by piece: a long trail would otherwise be read from a coarser map
    // that leaves the footpaths out.
    for (final piece in _pieces(way)) {
      final near = _near(await source.around(piece), piece);
      paths.addAll(near);
      for (final j in findJunctions(near)) {
        if (junctions.every((x) => distanceBetween(x.place, j.place) >= 8)) {
          junctions.add(j);
        }
      }
    }
    return trailCues(way, paths, junctions: junctions);
  } finally {
    await source.close();
  }
}

/// Turned round, a gap belongs to the point on its other side.
List<TrackPoint> _reversed(List<TrackPoint> trail) => [
      for (var i = trail.length - 1; i >= 0; i--)
        TrackPoint(
          lat: trail[i].lat,
          lon: trail[i].lon,
          accuracyM: trail[i].accuracyM,
          time: trail[i].time,
          gap: i + 1 < trail.length && trail[i + 1].gap,
          street: trail[i].street,
        ),
    ];

Iterable<List<TrackPoint>> _pieces(List<TrackPoint> way,
    {double lengthM = 400}) sync* {
  var piece = [way.first];
  var m = 0.0;
  for (var i = 1; i < way.length; i++) {
    piece.add(way[i]);
    m += distanceBetween(way[i - 1], way[i]);
    if (m >= lengthM) {
      yield piece;
      piece = [way[i]];
      m = 0;
    }
  }
  if (piece.length > 1) yield piece;
}

/// The parts of [lines] within about 60 m of the area [piece] covers.
List<PathLine> _near(List<PathLine> lines, List<TrackPoint> piece) {
  const pad = 60 / 111195.0, padLon = pad * 1.6;
  var south = piece.first.lat, north = south;
  var west = piece.first.lon, east = west;
  for (final p in piece) {
    if (p.lat < south) south = p.lat;
    if (p.lat > north) north = p.lat;
    if (p.lon < west) west = p.lon;
    if (p.lon > east) east = p.lon;
  }
  bool inside((double, double) a, (double, double) b) =>
      !((a.$1 < south - pad && b.$1 < south - pad) ||
          (a.$1 > north + pad && b.$1 > north + pad) ||
          (a.$2 < west - padLon && b.$2 < west - padLon) ||
          (a.$2 > east + padLon && b.$2 > east + padLon));
  final out = <PathLine>[];
  for (final l in lines) {
    var run = <(double, double)>[];
    for (var i = 1; i < l.points.length; i++) {
      if (inside(l.points[i - 1], l.points[i])) {
        if (run.isEmpty) run.add(l.points[i - 1]);
        run.add(l.points[i]);
      } else if (run.isNotEmpty) {
        out.add(PathLine(run));
        run = [];
      }
    }
    if (run.isNotEmpty) out.add(PathLine(run));
  }
  return out;
}
