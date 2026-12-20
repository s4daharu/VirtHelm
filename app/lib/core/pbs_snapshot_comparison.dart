import 'pbs_browser.dart';
import 'pbs_snapshot_contents.dart';

/// In an accepted, loaded response, a disputed timestamp may be observed but
/// its record cannot be used as evidence; a missing slot is different.
typedef PbsIncidentSlot = ({DateTime time, PbsSnapshot? snapshot});
typedef PbsIncidentBounds = ({
  DateTime incident,
  PbsIncidentSlot? atOrBefore,
  PbsIncidentSlot? after,
});

/// Strict UTC wall-clock input, never Dart's lenient date normalization.
DateTime? parsePbsIncidentUtc(String raw) {
  if (raw.length != 16 && raw.length != 19) return null;
  final pattern = RegExp(
    r'^([0-9]{4})-([0-9]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2})(?::([0-9]{2}))?$',
  );
  final m = pattern.firstMatch(raw);
  if (m == null || m.end != raw.length) return null;
  int n(int group) => int.parse(m.group(group) ?? '0');
  final year = n(1), month = n(2), day = n(3);
  final hour = n(4), minute = n(5), second = n(6);
  if (year < 1970 ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > 31 ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    return null;
  }
  final parsed = DateTime.utc(year, month, day, hour, minute, second);
  return parsed.day == day && parsed.month == month ? parsed : null;
}

enum PbsEntryListState {
  reported,
  empty,
  notReported,
  unrecognized,
  tooMany,
  omitted,
}

typedef PbsEntryComparison = ({
  PbsEntryListState earlier,
  PbsEntryListState later,
  Map<PbsContentKind, ({int earlier, int later})>? byKind,
});

PbsEntryListState _entryState(PbsSnapshotContents value) =>
    switch (value.state) {
      PbsContentsState.notReported => PbsEntryListState.notReported,
      PbsContentsState.unrecognized => PbsEntryListState.unrecognized,
      PbsContentsState.tooMany => PbsEntryListState.tooMany,
      PbsContentsState.reported when value.omitted != 0 =>
        PbsEntryListState.omitted,
      PbsContentsState.reported when value.counts.isEmpty =>
        PbsEntryListState.empty,
      PbsContentsState.reported => PbsEntryListState.reported,
    };

PbsEntryComparison _compareEntries(
  PbsSnapshotContents early,
  PbsSnapshotContents late,
) {
  bool usable(PbsEntryListState state) =>
      state == PbsEntryListState.reported || state == PbsEntryListState.empty;
  final a = _entryState(early), b = _entryState(late);
  // Missing size or encryption evidence does not invalidate a name category.
  // Never turn an absent/invalid list, or omitted names, into zeroes.
  return (
    earlier: a,
    later: b,
    byKind: usable(a) && usable(b)
        ? Map.unmodifiable({
            for (final kind in PbsContentKind.values)
              kind: (
                earlier: early.counts[kind] ?? 0,
                later: late.counts[kind] ?? 0,
              ),
          })
        : null,
  );
}

typedef PbsSnapshotPair = ({
  PbsSnapshot earlier,
  PbsSnapshot later,
  Duration gap,
  PbsEntryComparison? entries,
});

/// A pure comparison of one accepted loaded list. The route must still
/// own this window and check the selected datastore, namespace and group.
final class PbsSnapshotPairWindow {
  PbsSnapshotPairWindow(PbsSnapshotRows rows)
    : _items = _uniqueTimes(rows),
      reportedContents = rows.reportedContents.length <= pbsMaxVisibleRows
          ? Map.unmodifiable(rows.reportedContents)
          : const {} {
    _canCompareEntries =
        !rows.truncated &&
        rows.malformed == 0 &&
        rows.disputedEpochMicros.isEmpty &&
        _items.length == rows.items.length &&
        !_items.containsValue(null) &&
        rows.reportedContents.length <= pbsMaxVisibleRows &&
        reportedContents.keys.every(_items.containsKey);
  }

  /// The same bounded receipt is shared with the individual contents panel.
  final Map<int, PbsSnapshotContents> reportedContents;
  late final bool _canCompareEntries;

  final Map<int, PbsSnapshot?> _items;

  int get comparableCount => _items.values.whereType<PbsSnapshot>().length;
  PbsSnapshot? snapshotAt(int epochMicros) => _items[epochMicros];
  bool canSelect(int epochMicros) => snapshotAt(epochMicros) != null;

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
      entries: _canCompareEntries
          ? _compareEntries(
              reportedContents[times.first] ?? PbsSnapshotContents.notReported,
              reportedContents[times.last] ?? PbsSnapshotContents.notReported,
            )
          : null,
    );
  }

  // The temporal boundary is an observed time, not a recommendation. Keep a
  // disputed nearest slot visible as disputed rather than returning an older
  // unambiguous point in its place. No ranking by verification or protection.
  PbsIncidentBounds aroundIncident(DateTime cutoff) {
    final micros = cutoff.microsecondsSinceEpoch;
    int? previous, next;
    for (final time in _items.keys) {
      if (time <= micros && (previous == null || time > previous)) {
        previous = time;
      }
      if (time > micros && (next == null || time < next)) next = time;
    }
    PbsIncidentSlot? slot(int? epoch) => epoch == null
        ? null
        : (
            time: DateTime.fromMicrosecondsSinceEpoch(epoch, isUtc: true),
            snapshot: _items[epoch],
          );
    return (
      incident: cutoff.toUtc(),
      atOrBefore: slot(previous),
      after: slot(next),
    );
  }

  static Map<int, PbsSnapshot?> _uniqueTimes(PbsSnapshotRows rows) {
    if (rows.items.length > pbsMaxVisibleRows ||
        rows.disputedEpochMicros.length > pbsMaxVisibleRows) {
      return const {};
    }
    final disputed = {...rows.disputedEpochMicros};
    final items = <int, PbsSnapshot?>{};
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
      if (items.containsKey(time)) items[time] = null;
    }
    return Map.unmodifiable(items);
  }
}
