/// Which journey is highlighted on the Map tab.
///
/// Trails often share a path, so one tap can touch several. The first is
/// highlighted; [next] and [previous] step through the others.
class JourneyPicker {
  List<int> _ids = const [];
  int _at = 0;

  int? get selected => _ids.isEmpty ? null : _ids[_at];
  int get count => _ids.length;

  /// 1-based place in the list, for "2 of 3".
  int get position => _ids.isEmpty ? 0 : _at + 1;

  /// The journeys under a tap; none clears the highlight. Tapping the same
  /// spot again moves on to the next journey there.
  void tapped(Iterable<int> ids) {
    final hit = ids.toSet().toList()..sort((a, b) => b.compareTo(a));
    final same = hit.length == _ids.length && hit.every(_ids.contains);
    if (same && hit.length > 1) {
      next();
    } else {
      _ids = hit;
      _at = 0;
    }
  }

  void next() => _step(1);
  void previous() => _step(-1);
  void _step(int by) {
    if (_ids.isNotEmpty) _at = (_at + by) % _ids.length;
  }

  /// Forget journeys that are gone or filtered out.
  void keepOnly(Set<int> shown) {
    final was = selected;
    _ids = [for (final id in _ids) if (shown.contains(id)) id];
    final i = was == null ? -1 : _ids.indexOf(was);
    _at = i < 0 ? 0 : i;
  }

  void clear() {
    _ids = const [];
    _at = 0;
  }
}
