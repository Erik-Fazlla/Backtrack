import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/angles.dart';
import '../core/facing.dart';

/// Which way the phone points, in degrees from true north, smoothed
/// (PhoneDirection.kt).
/// Works standing still and without GPS. On only while the app is open.
class HeadingService extends ChangeNotifier {
  HeadingService({this._source});

  static const _channel = EventChannel('backtrack/direction');

  /// (heading, accuracy) in degrees.
  final Stream<(double?, double?)> Function()? _source;

  /// All the phone said last, for the log.
  Map<Object?, Object?>? get raw => _sub == null ? null : _raw;
  Map<Object?, Object?>? _raw;

  Stream<(double?, double?)> _phone() =>
      _channel.receiveBroadcastStream().map((e) {
        final m = _raw = e as Map<Object?, Object?>;
        return ((m['deg'] as num?)?.toDouble(), (m['err'] as num?)?.toDouble());
      });

  StreamSubscription<(double?, double?)>? _sub;
  double? _heading;
  double? _accuracy;
  double _lastNotified = -999;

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
    _sub = (_source ?? _phone)().listen((e) {
      final (h, acc) = e;
      if (h == null) return _forget();
      _keepFresh();
      _heading = smoothAngle(_heading, h, 0.25);
      // Redraw when the arrow has to appear, go or change its word.
      final other = (acc ?? 0) != (_accuracy ?? 0);
      _accuracy = acc;
      // Redraw only for visible changes (sensor fires ~20-60x a second).
      var d = (_heading! - _lastNotified).abs() % 360;
      if (d > 180) d = 360 - d;
      if (d >= 1.5 || other) {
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
