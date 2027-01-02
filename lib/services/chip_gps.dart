import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/geo.dart';
import '../core/kalman.dart';
import '../core/point_filter.dart';
import '../core/street_lock.dart';

/// Positions straight from the GPS chip while recording or guiding.
///
/// Android's blended position can run 15 to 20 m behind you (walk of
/// 2026-12-31). This one makes warnings come sooner and is logged next to it.
/// Whatever goes wrong here, the app goes on with the blended position.
class ChipGps {
  ChipGps({Stream<Object?> Function()? events, this.logDir, DateTime Function()? now})
      : _events = events ??
            (() => const EventChannel('backtrack/chip').receiveBroadcastStream()),
        _now = now ?? DateTime.now;

  final Stream<Object?> Function() _events;
  final Directory? logDir;
  final DateTime Function() _now;

  /// Older than this it says nothing about where you are now.
  static const _fresh = Duration(seconds: 3);

  /// In a narrow street the chip strays: then it has no say.
  static const _maxAccuracyM = 12.0;

  StreamSubscription<Object?>? _sub;
  PointFilter _filter = PointFilter(maxAccuracyM: _maxAccuracyM);
  PositionSmoother _smoother = PositionSmoother();
  TrackPoint? _me;
  DateTime? _at;
  File? _log;
  Future<void> _writes = Future.value();

  bool get on => _sub != null;

  final _street = StreetLock();

  /// The phone holds your direction to the street's: the position may be off.
  bool get onStreet => on && _street.heldAt(_now());

  /// Where you are now, or null when the chip does not know well enough.
  TrackPoint? get me {
    final at = _at;
    return at == null || _now().difference(at) > _fresh ? null : _me;
  }

  /// Follow the recording and the guiding.
  void run(bool wanted) {
    if (wanted == on) return;
    if (!wanted) {
      unawaited(_sub?.cancel());
      _sub = null;
      _me = null;
      _at = null;
      return;
    }
    _street.restart();
    _filter = PointFilter(maxAccuracyM: _maxAccuracyM);
    _smoother = PositionSmoother();
    final stamp = _now()
        .toUtc()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(RegExp('[-:]'), '')
        .replaceAll('T', '_');
    _log = logDir == null ? null : File('${logDir!.path}/chip_$stamp.jsonl');
    _sub = _events().listen(_onEvent,
        onError: (Object e) => debugPrint('[chip] $e'));
  }

  void _onEvent(Object? e) {
    try {
      final m = (e as Map).cast<String, Object?>();
      final now = _now();
      _write({...m, 'at': now.toUtc().millisecondsSinceEpoch});
      final p = TrackPoint(
        lat: (m['lat'] as num).toDouble(),
        lon: (m['lon'] as num).toDouble(),
        accuracyM: (m['acc'] as num).toDouble(),
        speedMps: (m['spd'] as num?)?.toDouble(),
        headingDeg: (m['hdg'] as num?)?.toDouble(),
        time: DateTime.fromMillisecondsSinceEpoch((m['t'] as num).toInt(),
            isUtc: true),
      );
      _street.add(p.headingDeg, p.speedMps, now);
      if (!_filter.accept(p)) return;
      _me = _smoother.update(p);
      _at = now;
    } catch (e) {
      debugPrint('[chip] $e');
    }
  }

  void _write(Map<String, Object?> line) {
    final f = _log;
    if (f == null) return;
    _writes = _writes.then((_) async {
      try {
        await f.writeAsString('${jsonEncode(line)}\n', mode: FileMode.append);
      } catch (e) {
        debugPrint('[chip] log: $e');
      }
    });
  }
}
