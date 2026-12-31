import 'dart:convert';
import 'dart:io';

import '../core/geo.dart';
import '../core/route.dart';

class StoredSession {
  StoredSession(this.points,
      {required this.finished,
      required this.file,
      this.legs = RouteLeg.single,
      this.resumed = false,
      this.savedId,
      this.savedCount = 0});
  final List<TrackPoint> points;
  final List<RouteLeg> legs;
  final bool finished;

  /// Recording had gone on, but no point was saved since.
  final bool resumed;

  /// The journey in the Library, and how many points it was saved with.
  final int? savedId;
  final int savedCount;
  final File file;
}

/// Crash-safe storage for M0: one append-only JSON-lines file per session.
/// Every point is flushed to disk as it arrives, so a killed app loses
/// at most the point being written. (Replaced by drift/SQLite in M1.)
class TrackStore {
  TrackStore(this.dir);

  final Directory dir;
  File? _current;
  File? _raw;

  /// The session shown now, also after it was finished.
  File? last;

  static String _stamp(DateTime t) {
    final u = t.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${u.year}${two(u.month)}${two(u.day)}_'
        '${two(u.hour)}${two(u.minute)}${two(u.second)}';
  }

  Future<void> startSession(DateTime start,
      {Map<String, Object?>? meta,
      List<TrackPoint> prelude = const []}) async {
    await dir.create(recursive: true);
    _current = File('${dir.path}/session_${_stamp(start)}.jsonl');
    _raw = File('${dir.path}/raw_${_stamp(start)}.jsonl');
    last = _current;
    await _current!.writeAsString('', flush: true);
    // First raw line says how it was recorded, then the warm-up fixes seen
    // before Record (marked "pre" so replays skip them).
    final head = StringBuffer(
        '${jsonEncode({'meta': meta ?? const <String, Object?>{}})}\n');
    for (final p in prelude) {
      head.write('${jsonEncode({'pre': p.toJson()})}\n');
    }
    await _raw!.writeAsString(head.toString());
  }

  /// Session + raw log files of the most recent recording (for sharing).
  Future<List<File>> latestFiles() async {
    final s = await loadLatest();
    if (s == null) return const [];
    final raw = File(s.file.path.replaceFirst('session_', 'raw_'));
    return [s.file, if (await raw.exists()) raw];
  }

  /// Every fix the GPS delivered, before any filtering. Lets us replay a
  /// real walk on the PC and tune filters against real data.
  Future<void> appendRaw(TrackPoint p) async {
    final f = _raw;
    if (f == null) return;
    await f.writeAsString('${jsonEncode(p.toJson())}\n',
        mode: FileMode.append);
  }

  Future<void> append(TrackPoint p) async {
    final f = _current;
    if (f == null) return;
    await f.writeAsString('${jsonEncode(p.toJson())}\n',
        mode: FileMode.append, flush: true);
  }

  /// A better reading of the start, taken before walking off.
  Future<void> appendStart(TrackPoint p) async {
    final f = _current;
    if (f == null) return;
    await f.writeAsString('${jsonEncode({'start': p.toJson()})}\n',
        mode: FileMode.append, flush: true);
  }

  /// Turned round ([back]) or off to a new destination.
  Future<void> appendTurn({required bool back}) async {
    final f = _current;
    if (f == null) return;
    await f.writeAsString('${jsonEncode({'back': back})}\n',
        mode: FileMode.append, flush: true);
  }

  /// Go on with the finished session.
  Future<void> reopen() async {
    final f = last;
    if (f == null) return;
    resume(f);
    await f.writeAsString('${jsonEncode({'resume': true})}\n',
        mode: FileMode.append, flush: true);
  }

  /// In the Library as journey [id] with the first [count] points.
  Future<void> appendSaved(int? id, int count) async {
    final f = last;
    if (f == null) return;
    await f.writeAsString('${jsonEncode({'saved': id, 'n': count})}\n',
        mode: FileMode.append, flush: true);
  }

  Future<void> finish() async {
    final f = _current;
    if (f == null) return;
    await f.writeAsString('${jsonEncode({'end': true})}\n',
        mode: FileMode.append, flush: true);
    _current = null;
    _raw = null;
  }

  Future<StoredSession?> loadLatest() async {
    if (!await dir.exists()) return null;
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) =>
            f.uri.pathSegments.last.startsWith('session_') &&
            f.path.endsWith('.jsonl'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    if (files.isEmpty) return null;
    final file = files.last;
    final points = <TrackPoint>[];
    var legs = RouteLeg.single;
    var finished = false, resumed = false;
    int? savedId;
    var savedCount = 0;
    for (final line in await file.readAsLines()) {
      if (line.trim().isEmpty) continue;
      try {
        final j = jsonDecode(line) as Map<String, Object?>;
        if (j['end'] == true) {
          finished = true;
        } else if (j['resume'] == true) {
          finished = false;
          resumed = true;
        } else if (j.containsKey('saved')) {
          savedId = j['saved'] as int?;
          savedCount = j['n'] as int;
        } else if (j['start'] case final Map<String, Object?> s) {
          if (points.length == 1) points[0] = TrackPoint.fromJson(s);
        } else if (j['back'] case final bool back) {
          legs = turn(legs, back: back, count: points.length);
        } else {
          points.add(TrackPoint.fromJson(j));
          resumed = false;
        }
      } on FormatException {
        // torn line from a kill mid-write: skip it
      }
    }
    return StoredSession(points,
        finished: finished,
        file: file,
        legs: legs,
        resumed: resumed,
        savedId: savedId,
        savedCount: savedCount);
  }

  /// Continue appending to an unfinished session after a restart.
  void resume(File file) {
    _current = last = file;
    _raw = File(file.path.replaceFirst('session_', 'raw_'));
  }
}
