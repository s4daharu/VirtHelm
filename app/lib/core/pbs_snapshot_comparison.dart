import 'pbs_browser.dart';

typedef PbsSnapshotPair = ({
  PbsSnapshot earlier,
  PbsSnapshot later,
  Duration gap,
});

/// A pure comparison of one accepted loaded list. The route must still
/// own this window and check the selected datastore, namespace and group.
final class PbsSnapshotPairWindow {
  PbsSnapshotPairWindow(PbsSnapshotRows rows) : _items = _uniqueTimes(rows);

  final Map<int, PbsSnapshot> _items;

  int get comparableCount => _items.length;
  bool canSelect(int epochMicros) => _items.containsKey(epochMicros);

  PbsSnapshotPair? compare(Set<int> selected) {
    if (selected.length != 2) return null;
    final times = selected.toList()..sort();
    final earlier = _items[times.first];
    final later = _items[times.last];
    if (earlier == null || later == null) return null;
    return (
      earlier: earlier,
      later: later,
      gap: later.time.difference(earlier.time),
    );
  }

  static Map<int, PbsSnapshot> _uniqueTimes(PbsSnapshotRows rows) {
    if (rows.items.length > pbsMaxVisibleRows ||
        rows.disputedEpochMicros.length > pbsMaxVisibleRows) {
      return const {};
    }
    final disputed = {...rows.disputedEpochMicros};
    final items = <int, PbsSnapshot>{};
    for (final row in rows.items) {
      final time = row.time.microsecondsSinceEpoch;
      if (time < 0 ||
          time > 253402300799 * Duration.microsecondsPerSecond ||
          time % Duration.microsecondsPerSecond != 0) {
        continue;
      }
      if (items.containsKey(time)) disputed.add(time);
      items[time] = row;
    }
    for (final time in disputed) {
      items.remove(time);
    }
    return Map.unmodifiable(items);
  }
}
