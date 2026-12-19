import 'pbs_browser.dart';
import 'pbs_snapshot_comparison.dart' show parsePbsIncidentUtc;

/// Only typed fields from one accepted job family and datastore.
typedef PbsWindowJob = ({
  String id,
  DateTime? nextAt,
  PbsPruneScheduling? scheduling,
});

typedef PbsJobWindowResult = ({
  DateTime start,
  DateTime end,
  List<({String id, DateTime time})> matches,
  int outside,
  int missing,
  int disabled,
  int unconfirmed,
});

final class PbsJobWindowSource {
  PbsJobWindowSource(List<PbsWindowJob> rows, {bool partial = false})
    : acceptedAt = DateTime.timestamp() {
    if (rows.length > pbsMaxVisibleRows) {
      _rows = const [];
      omitted = true;
      return;
    }
    final seen = <String>{};
    final valid = <String, PbsWindowJob>{};
    var skipped = partial;
    for (final row in rows) {
      if (!isPbsJobId(row.id) || !seen.add(row.id)) {
        valid.remove(row.id);
        skipped = true;
      } else {
        valid[row.id] = row;
      }
    }
    _rows = List.unmodifiable(valid.values);
    omitted = skipped;
  }

  final DateTime acceptedAt;
  late final List<PbsWindowJob> _rows;
  late final bool omitted;

  PbsJobWindowResult? compare(String startText, String endText) {
    final start = parsePbsIncidentUtc(startText);
    final end = parsePbsIncidentUtc(endText);
    if (start == null ||
        end == null ||
        start.millisecondsSinceEpoch <= 0 ||
        !end.isAfter(start) ||
        end.difference(start) > const Duration(days: 7)) {
      return null;
    }
    final matches = <({String id, DateTime time})>[];
    var missing = 0, outside = 0, disabled = 0, unconfirmed = 0;
    for (final row in _rows) {
      final time = row.nextAt;
      if (row.scheduling == PbsPruneScheduling.disabled) {
        disabled++;
      } else if (row.scheduling == PbsPruneScheduling.unconfirmed) {
        unconfirmed++;
      } else if (time == null ||
          !time.isUtc ||
          time.year > 9999 ||
          time.millisecondsSinceEpoch <= 0 ||
          time.millisecond != 0 ||
          time.microsecond != 0) {
        missing++;
      } else if (time.isBefore(start) || !time.isBefore(end)) {
        outside++;
      } else {
        matches.add((id: row.id, time: time));
      }
    }
    matches.sort((a, b) {
      final cmp = a.time.compareTo(b.time);
      return cmp == 0 ? a.id.compareTo(b.id) : cmp;
    });
    return (
      start: start,
      end: end,
      matches: List.unmodifiable(matches),
      outside: outside,
      missing: missing,
      disabled: disabled,
      unconfirmed: unconfirmed,
    );
  }
}
