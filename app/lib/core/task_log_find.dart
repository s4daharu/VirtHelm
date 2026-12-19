import 'models.dart';
import 'task_insights.dart';

/// An ephemeral view of uniquely identified, printable text on one accepted page.
/// Positions refer to displayed rows, never inferred server line numbers.
final class TaskLogFindPage {
  const TaskLogFindPage._(this.rows, this.partial, this.atVisitLimit);

  final List<TaskLogEntry> rows;
  final bool partial;
  final bool atVisitLimit;
  static const maxQueryUnits = 256;
  static final _unsafe = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
  );

  static bool _wellFormed(String value) {
    for (var i = 0; i < value.length; i++) {
      final c = value.codeUnitAt(i);
      if (c >= 0xd800 && c <= 0xdbff) {
        if (++i >= value.length) return false;
        final low = value.codeUnitAt(i);
        if (low < 0xdc00 || low > 0xdfff) return false;
      } else if (c >= 0xdc00 && c <= 0xdfff) {
        return false;
      }
    }
    return true;
  }

  static bool acceptsQuery(String text) =>
      text.length <= maxQueryUnits &&
      !_unsafe.hasMatch(text) &&
      _wellFormed(text);

  static TaskLogFindPage? fromInspection(TaskInspection inspection, int start) {
    final log = inspection.log;
    if (inspection.logError != null ||
        log == null ||
        start < 0 ||
        start >= taskInsightLogLimit ||
        start % taskInsightPageSize != 0 ||
        log.malformedRecords < 0 ||
        log.entries.length + log.malformedRecords > taskInsightPageSize) {
      return null;
    }
    final counts = <int, int>{};
    for (final row in log.entries) {
      counts.update(row.number, (n) => n + 1, ifAbsent: () => 1);
    }
    var partial = log.malformedRecords > 0;
    final rows = <TaskLogEntry>[];
    for (var i = 0; i < log.entries.length; i++) {
      final row = log.entries[i];
      if (row.number != start + i + 1) partial = true;
      if (row.number <= start ||
          row.number > start + taskInsightPageSize ||
          counts[row.number] != 1) {
        partial = true;
        continue;
      }
      var text = row.text;
      if (text.length > 500) {
        partial = true;
        // TaskLogEntry.fromApi appends a display marker after 500 UTF-16 units.
        // Neither that marker nor half of a split surrogate is source text.
        if (text.length != 501 || !text.endsWith('…')) continue;
        text = text.substring(0, 500);
        final last = text.codeUnitAt(499);
        if (last >= 0xd800 && last <= 0xdbff) text = text.substring(0, 499);
      }
      if (_unsafe.hasMatch(text) || !_wellFormed(text)) {
        partial = true;
        continue;
      }
      rows.add(
        identical(text, row.text)
            ? row
            : TaskLogEntry(number: row.number, text: text),
      );
    }
    rows.sort((a, b) => a.number.compareTo(b.number));
    return TaskLogFindPage._(
      List.unmodifiable(rows),
      partial,
      start + taskInsightPageSize >= taskInsightLogLimit,
    );
  }

  List<int> matching(String query) => query.isEmpty || !acceptsQuery(query)
      ? const []
      : [
          for (var i = 0; i < rows.length; i++)
            if (rows[i].text.contains(query)) i,
        ];
}
