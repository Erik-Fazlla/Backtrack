import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/hill_lines.dart';
import '../../services/map_files.dart';

/// The 3D landscape, drawn by a web page from the offline map and height
/// files. What is on it comes from [scene].
class Terrain3d extends StatefulWidget {
  const Terrain3d({
    super.key,
    required this.mapPath,
    required this.terrainPath,
    required this.scene,
    this.onReady,
    this.onMessage,
  });
  final String mapPath, terrainPath;

  /// The call that draws the first picture, once the page is up.
  final Future<String?> Function(MapFiles files) scene;
  final VoidCallback? onReady;

  /// Other things the page says.
  final void Function(Map<dynamic, dynamic> message)? onMessage;

  @override
  State<Terrain3d> createState() => Terrain3dState();
}

class Terrain3dState extends State<Terrain3d> {
  MethodChannel? _channel;
  MapFiles? _files;
  HillLines? _hills;
  bool _ready = false;
  String? _error;
  Timer? _slow;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _slow?.cancel();
    _channel?.setMethodCallHandler(null);
    _files?.close();
    _hills?.close();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final hills = await HillLines.open(widget.terrainPath);
      final files = await MapFiles.open(
        mapPath: widget.mapPath,
        terrainPath: widget.terrainPath,
        asset: (p) async => Uint8List.sublistView(await rootBundle.load(p)),
        hillLines: (z, x, y) => hills.vectorTile((z: z, x: x, y: y)),
      );
      if (!mounted) {
        await hills.close();
        return files.close();
      }
      _hills = hills;
      setState(() => _files = files);
      _slow = Timer(const Duration(seconds: 25), () {
        if (mounted && !_ready) {
          setState(() => _error = 'The 3D view did not start on this phone.');
        }
      });
    } catch (e) {
      debugPrint('[3d] $e');
      if (mounted) setState(() => _error = 'Could not open the map files.');
    }
  }

  void _created(int id) {
    if (!mounted) return;
    _channel = MethodChannel('backtrack/terrain3d/$id')
      ..setMethodCallHandler(_onCall)
      ..invokeMethod<void>('open');
  }

  Future<Object?> _onCall(MethodCall call) async {
    final files = _files;
    if (!mounted || files == null) return null;
    switch (call.method) {
      case 'file':
        final r = await files.read(call.arguments as String);
        return {
          'status': r.status,
          'type': r.type,
          'bytes': Uint8List.fromList(r.bytes),
        };
      case 'message':
        final m = jsonDecode(call.arguments as String) as Map;
        if (m['loaded'] == true) {
          final js = await widget.scene(files);
          if (js != null && mounted) await _channel?.invokeMethod('run', js);
        } else if (m['ready'] == true) {
          setState(() {
            _ready = true;
            _error = null;
          });
          widget.onReady?.call();
        } else if (m['error'] != null) {
          debugPrint('[3d] ${m['error']}');
        } else {
          widget.onMessage?.call(m);
        }
    }
    return null;
  }

  /// Nothing happens before the first picture is there.
  Future<void> run(String js) async {
    if (_ready) await _channel?.invokeMethod('run', js);
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          if (_files != null)
            AndroidView(
              viewType: 'backtrack/terrain3d',
              onPlatformViewCreated: _created,
              gestureRecognizers: {
                Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new),
              },
            ),
          if (_error != null)
            Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error!),
                ),
              ),
            )
          else if (!_ready)
            const Center(child: CircularProgressIndicator()),
        ],
      );
}
