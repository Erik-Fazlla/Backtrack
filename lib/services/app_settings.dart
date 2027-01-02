import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Look of the offline map.
enum MapStyle { light, dark }

/// Small persisted settings, stored as JSON next to the recordings.
class AppSettings extends ChangeNotifier {
  AppSettings(this.file);

  final File file;
  MapStyle _mapStyle = MapStyle.light;
  MapStyle get mapStyle => _mapStyle;

  /// Show trails pulled onto nearby mapped paths (display only).
  bool _snapToPaths = false;
  bool get snapToPaths => _snapToPaths;

  /// Streets drawn softly, so the trail stands out.
  bool _calmRoads = true;
  bool get calmRoads => _calmRoads;

  /// Speak the directions while guiding.
  bool _voice = false;
  bool get voice => _voice;

  /// Offer the "turn the map with me" mode on the compass button.
  bool _turnWithMe = false;
  bool get turnWithMe => _turnWithMe;

  /// Record screen shows the map full screen.
  bool _fullMap = false;
  bool get fullMap => _fullMap;

  /// How it works was never shown on this phone. False until [load].
  bool _howSeen = true;
  bool get firstRun => !_howSeen;

  Future<void> setHowSeen() async {
    if (_howSeen) return;
    _howSeen = true;
    await _save();
  }

  Future<void> load() async {
    _howSeen = false;
    try {
      if (!await file.exists()) return;
      final j = jsonDecode(await file.readAsString()) as Map<String, Object?>;
      _mapStyle = MapStyle.values.firstWhere(
        (m) => m.name == j['mapStyle'],
        orElse: () => MapStyle.light,
      );
      _snapToPaths = j['snapToPaths'] == true;
      _calmRoads = j['calmRoads'] != false;
      _voice = j['voice'] == true;
      _turnWithMe = j['turnWithMe'] == true;
      _fullMap = j['fullMap'] == true;
      _howSeen = j['howSeen'] == true;
    } on FormatException {
      // corrupt file: keep defaults
    }
  }

  Future<void> setMapStyle(MapStyle m) async {
    if (m == _mapStyle) return;
    _mapStyle = m;
    await _save();
  }

  Future<void> setSnapToPaths(bool v) async {
    if (v == _snapToPaths) return;
    _snapToPaths = v;
    await _save();
  }

  Future<void> setCalmRoads(bool v) async {
    if (v == _calmRoads) return;
    _calmRoads = v;
    await _save();
  }

  Future<void> setVoice(bool v) async {
    if (v == _voice) return;
    _voice = v;
    await _save();
  }

  Future<void> setTurnWithMe(bool v) async {
    if (v == _turnWithMe) return;
    _turnWithMe = v;
    await _save();
  }

  Future<void> setFullMap(bool v) async {
    if (v == _fullMap) return;
    _fullMap = v;
    await _save();
  }

  Future<void> _save() async {
    notifyListeners();
    await file.parent.create(recursive: true);
    await file.writeAsString(
        jsonEncode({
          'mapStyle': _mapStyle.name,
          'snapToPaths': _snapToPaths,
          'calmRoads': _calmRoads,
          'voice': _voice,
          'turnWithMe': _turnWithMe,
          'fullMap': _fullMap,
          'howSeen': _howSeen,
        }),
        flush: true);
  }
}
