import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/angles.dart';
import '../core/facing.dart';
import '../core/heading_keeper.dart';

/// Which way the phone points, in degrees from true north, smoothed
/// (PhoneDirection.kt).
/// Works standing still and without GPS. On only while the app is open.
class HeadingService extends ChangeNotifier {
  HeadingService({this._source});

  static const _channel = EventChannel('backtrack/direction');

  /// (heading, accuracy) in degrees.
  final Stream<(double?, double?)> Function()? _source;

  /// All the phone said last, for the log.
  Map<Object?, Object?>? get raw => _sub == null || _raw == null
      ? null
      : {
          ..._raw!,
          'use': _heading,
          'useErr': _accuracy,
          if (_keeper.suspect) 'suspect': true,
        };
  Map<Object?, Object?>? _raw;

  Stream<(double?, double?)> _phone() =>
      _channel.receiveBroadcastStream().map((e) {
        final m = _raw = e as Map<Object?, Object?>;
        double? v(String k) => switch (m[k]) {
              final num n when n.isFinite => n.toDouble(),
              _ => null,
            };
        return _keeper.add(v('deg'), v('err'), v('turn'), _clock.elapsed);
      });

  /// Learned afresh each time: the gyroscope's zero changes when it restarts.
  HeadingKeeper _keeper = HeadingKeeper();
  final _clock = Stopwatch()..start();

  /// The way you walk, from the GPS.
  void walking(double deg) => _keeper.walking(deg, _clock.elapsed);

  StreamSubscription<(double?, double?)>? _sub;
  double? _heading;
  double? _accuracy;
  double _lastNotified = -999;
  int _lastBand = -1;
  final _sinceNotified = Stopwatch();

  /// Redrawing the arrow and the map costs time: 12 times a second is smooth.
  static const _minGapMs = 80;

  /// What the arrow and the map make of the accuracy. Not the number itself:
  /// it changes with every reading.
  static int _band(double? acc) => acc == null
      ? 0
      : acc <= compassSureDeg
      ? 1
      : acc <= compassRoughDeg
      ? 2
      : 3;

  /// Degrees clockwise from north, or null (no compass / not started).
  double? get heading => _heading;

  /// How wrong it may be in degrees (rough), or null when unknown.
  double? get accuracyDeg => _accuracy;

  /// For the map: null when the compass cannot be trusted at all.
  double? get trustedHeading =>
      (_accuracy ?? 0) > compassRoughDeg ? null : _heading;

  bool get running => _sub != null;

  void start() {
    if (_sub != null) return;
    _keeper = HeadingKeeper();
    _sub = (_source ?? _phone)().listen((e) {
      final (h, acc) = e;
      if (h == null) return _forget();
      _keepFresh();
      _heading = smoothAngle(_heading, h, 0.25);
      final before = _accuracy;
      _accuracy = acc == null || before == null
          ? acc
          : before + 0.15 * (acc - before);
      // Redraw when the arrow has to appear, go or change its word.
      final band = _band(_accuracy);
      // Redraw only for visible changes (sensor fires ~20-60x a second).
      var d = (_heading! - _lastNotified).abs() % 360;
      if (d > 180) d = 360 - d;
      if ((d >= 1.5 || band != _lastBand) &&
          (!_sinceNotified.isRunning ||
              _sinceNotified.elapsedMilliseconds >= _minGapMs)) {
        _lastBand = band;
        _sinceNotified
          ..reset()
          ..start();
        _lastNotified = _heading!;
        notifyListeners();
      }
    }, onError: (Object e) => debugPrint('[compass] $e'));
  }

  Timer? _silence;

  /// The sensor went quiet: what it said last is not where you face now.
  void _keepFresh() {
    if (_source != null) return;
    _silence?.cancel();
    _silence = Timer(const Duration(seconds: 2), _forget);
  }

  void _forget() {
    if (_heading == null) return;
    _heading = null;
    _accuracy = null;
    _lastBand = -1;
    _sinceNotified.stop();
    notifyListeners();
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _silence?.cancel();
    _heading = null;
    _accuracy = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
