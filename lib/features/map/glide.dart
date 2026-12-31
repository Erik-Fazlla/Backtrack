import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../core/geo.dart';

/// The GPS gives one position a second. In between, the dot moves on at your
/// speed and direction (on screen only), so it glides instead of jumping.
class Glide extends StatefulWidget {
  const Glide({
    super.key,
    required this.fix,
    required this.active,
    required this.builder,
    this.onMove,
  });
  final TrackPoint? fix;
  final bool active;
  final Widget Function(TrackPoint? shown) builder;
  final void Function(TrackPoint shown)? onMove;

  @override
  State<Glide> createState() => _GlideState();
}

class _GlideState extends State<Glide> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  late TrackPoint? _shown = widget.fix;
  DateTime _arrivedAt = DateTime.now();
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(Glide old) {
    super.didUpdateWidget(old);
    if (!identical(old.fix, widget.fix)) {
      _shown = widget.fix;
      _arrivedAt = DateTime.now();
    }
    _sync();
  }

  void _sync() {
    if (widget.active && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!widget.active && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (elapsed - _last < const Duration(milliseconds: 50)) return;
    _last = elapsed;
    final fix = widget.fix;
    if (fix == null) return;
    final d = extrapolate(fix, DateTime.now().difference(_arrivedAt));
    if (d.lat == _shown?.lat && d.lon == _shown?.lon) return;
    setState(() => _shown = d);
    widget.onMove?.call(d);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_shown);
}
