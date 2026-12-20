import 'pbs_browser.dart' show PbsSnapshotRows, pbsMaxVisibleRows;
import 'pbs_snapshot_comparison.dart' show parsePbsIncidentUtc;

typedef PbsSnapshotDay = ({DateTime date, List<DateTime> times});

/// A receipt of timestamps only. A partial list cannot support daily counts.
final class PbsSnapshotDayIndex {
  PbsSnapshotDayIndex._(this._days, this.suggestedStart);

  final Map<DateTime, List<DateTime>> _days;
  final String? suggestedStart;

  static String formatDay(DateTime utc) =>
      utc.toIso8601String().substring(0, 10);

  static PbsSnapshotDayIndex? fromRows(PbsSnapshotRows rows) {
    if (rows.malformed != 0 ||
        rows.truncated ||
        rows.disputedEpochMicros.isNotEmpty ||
        rows.items.length > pbsMaxVisibleRows) {
      return null;
    }
    final sorted = <DateTime>[];
    final seen = <DateTime>{};
    for (final row in rows.items) {
      final stamp = row.time;
      if (!stamp.isUtc ||
          stamp.year < 1970 ||
          stamp.year > 9999 ||
          stamp.millisecond != 0 ||
          stamp.microsecond != 0 ||
          !seen.add(stamp)) {
        return null;
      }
      sorted.add(stamp);
    }
    sorted.sort();
    final days = <DateTime, List<DateTime>>{};
    for (final stamp in sorted) {
      final day = DateTime.utc(stamp.year, stamp.month, stamp.day);
      (days[day] ??= []).add(stamp);
    }
    final lastDay = days.keys.lastOrNull;
    final suggested = lastDay?.subtract(const Duration(days: 6));
    return PbsSnapshotDayIndex._(
      {
        for (final entry in days.entries)
          entry.key: List.unmodifiable(entry.value),
      },
      suggested == null
          ? null
          : formatDay(suggested.year < 1970 ? DateTime.utc(1970) : suggested),
    );
  }

  List<PbsSnapshotDay>? weekStarting(String input) {
    if (input.length != 10) return null;
    final first = parsePbsIncidentUtc('$input 00:00');
    if (first == null || first.add(const Duration(days: 6)).year > 9999) {
      return null;
    }
    return List.unmodifiable(
      List.generate(7, (i) {
        final day = first.add(Duration(days: i));
        return (date: day, times: _days[day] ?? const <DateTime>[]);
      }),
    );
  }
}
