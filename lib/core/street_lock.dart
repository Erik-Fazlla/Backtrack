/// Notices when the phone holds your direction to that of the street.
///
/// On the walks of 2027-01-02 the GPS of a Redmi Note 13 Pro+ kept reporting
/// exactly 298.00 degrees, the direction of the street, while the walker had
/// turned into a park. Measured directions have decimals and never repeat;
/// held ones are whole numbers and repeat exactly (1493 of 1494). The position
/// slides along with it, up to 31 m from the real path.
class StreetLock {
  /// This many exact repeats in a row, one a second.
  static const _repeats = 3;

  /// The position needs a while to come back.
  static const keep = Duration(seconds: 15);
  static const _minSpeedMps = 0.3;

  double? _last;
  int _run = 0;

  /// A phone that only ever gives whole degrees says nothing this way. Until
  /// this one has shown decimals nothing counts as held.
  int _changed = 0;
  int _decimals = 0;
  DateTime? _heldAt;

  void add(double? headingDeg, double? speedMps, DateTime time) {
    if (headingDeg == null || (speedMps ?? 0) < _minSpeedMps) {
      _last = null;
      _run = 0;
      return;
    }
    final last = _last;
    _last = headingDeg;
    final whole = (headingDeg - headingDeg.round()).abs() < 1e-3;
    if (last != null && (headingDeg - last).abs() < 1e-6) {
      _run = whole ? _run + 1 : 0;
    } else {
      _run = 0;
      if (last != null) {
        _changed++;
        if (!whole) _decimals++;
      }
    }
    if (_run >= _repeats && _changed >= 5 && _decimals * 2 > _changed) {
      _heldAt = time;
    }
  }

  /// Held now or a moment ago.
  bool heldAt(DateTime now) {
    final at = _heldAt;
    return at != null && now.difference(at).abs() <= keep;
  }

  /// A new recording; what was learnt about this phone stays.
  void restart() {
    _last = null;
    _run = 0;
    _heldAt = null;
  }
}
