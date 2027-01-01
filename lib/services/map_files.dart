import 'package:pmtiles/pmtiles.dart';

typedef MapReply = ({int status, String type, List<int> bytes});

/// Answers the 3D view's file requests from the phone's own storage.
///
/// The 3D view is a web page shown inside the app. It asks for map tiles,
/// height tiles, fonts and its own scripts by address; every request is
/// answered here, so nothing goes over the network.
class MapFiles {
  MapFiles._(this._map, this._terrain, this._asset, this._hillLines);

  final PmTilesArchive _map;
  final PmTilesArchive _terrain;
  final Future<List<int>> Function(String path) _asset;

  /// Makes the height lines of one tile.
  final Future<List<int>> Function(int z, int x, int y)? _hillLines;

  int get mapMaxZoom => _map.maxZoom;
  int get terrainMaxZoom => _terrain.maxZoom;

  static Future<MapFiles> open({
    required String mapPath,
    required String terrainPath,
    required Future<List<int>> Function(String path) asset,
    Future<List<int>> Function(int z, int x, int y)? hillLines,
  }) async {
    final map = await PmTilesArchive.from(mapPath);
    try {
      return MapFiles._(
          map, await PmTilesArchive.from(terrainPath), asset, hillLines);
    } catch (_) {
      await map.close();
      rethrow;
    }
  }

  Future<void> close() async {
    await _map.close();
    await _terrain.close();
  }

  static const _types = {
    'html': 'text/html',
    'mjs': 'text/javascript',
    'css': 'text/css',
    'json': 'application/json',
    'pbf': 'application/x-protobuf',
  };
  static const MapReply _missing = (status: 404, type: 'text/plain', bytes: []);

  static final _tile = RegExp(r'^/(map|terrain|hills)/(\d+)/(\d+)/(\d+)$');
  static final _file = RegExp(r'^/(map3d|style)/([\w./-]+)$');

  Future<MapReply> read(String path) async {
    final t = _tile.firstMatch(path);
    if (t != null) {
      if (t[1] == 'hills') {
        var bytes = const <int>[];
        try {
          bytes = await _hillLines?.call(
                  int.parse(t[2]!), int.parse(t[3]!), int.parse(t[4]!)) ??
              bytes;
        } catch (_) {
          // No lines here.
        }
        return (status: 200, type: 'application/x-protobuf', bytes: bytes);
      }
      final terrain = t[1] == 'terrain';
      try {
        final id = ZXY(int.parse(t[2]!), int.parse(t[3]!), int.parse(t[4]!))
            .toTileId();
        final tile = await (terrain ? _terrain : _map).tile(id);
        return (
          status: 200,
          type: terrain ? 'image/webp' : 'application/x-protobuf',
          bytes: tile.bytes(),
        );
      } catch (_) {
        // Outside the region: an empty map tile, or no height data.
        return terrain
            ? _missing
            : (status: 200, type: 'application/x-protobuf', bytes: <int>[]);
      }
    }
    final f = _file.firstMatch(path);
    if (f == null || f[2]!.contains('..')) return _missing;
    try {
      return (
        status: 200,
        type: _types[f[2]!.split('.').last] ?? 'application/octet-stream',
        bytes: await _asset(
            'assets/${f[1] == 'style' ? 'map' : 'map3d'}/${f[2]}'),
      );
    } catch (_) {
      return _missing;
    }
  }
}
