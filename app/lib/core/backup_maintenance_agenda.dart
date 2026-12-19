import 'backup_schedule.dart';

enum AgendaGroup { inside, before, after, disabled, unconfirmed, unusable }

typedef AgendaRow = ({String id, DateTime? time});

String agendaUtc(DateTime date) =>
    date.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ');

DateTime? _utcInput(String text) {
  if (text.length != 16 && text.length != 19) return null;
  final seconds = text.length == 16 ? '$text:00' : text;
  final date = DateTime.tryParse('${seconds}Z');
  // Round trip rejects normalized invalid days, offsets, or noncanonical input.
  return date != null && agendaUtc(date) == seconds ? date : null;
}

/// One projection of a PVE schedule index, not a calendar evaluator.
final class BackupMaintenanceAgenda {
  BackupMaintenanceAgenda._(
    this.start,
    this.end,
    this.inspectedAt,
    this.incomplete,
  );
  final DateTime start, end, inspectedAt;
  final bool incomplete;
  final _groups = <AgendaGroup, List<AgendaRow>>{};
  List<AgendaRow> rows(AgendaGroup kind) =>
      _groups[kind] ?? const <AgendaRow>[];

  static const maxAge = Duration(minutes: 5);
  static const horizon = Duration(days: 90);
  static BackupMaintenanceAgenda? build(
    BackupScheduleInventory read,
    String startText,
    String endText, {
    required DateTime now,
  }) {
    final start = _utcInput(startText), end = _utcInput(endText);
    final age = now.difference(read.fetchedAt);
    if (age.isNegative ||
        age >= maxAge ||
        start == null ||
        end == null ||
        !start.isAfter(now) ||
        !end.isAfter(start) ||
        end.difference(start) > const Duration(days: 7) ||
        end.difference(now) > horizon) {
      return null;
    }
    final ids = <String>{};
    final incomplete =
        read.scanLimited ||
        read.truncated ||
        read.skipped != 0 ||
        read.rows.any((r) => !ids.add(r.id.toLowerCase()));
    final plan = BackupMaintenanceAgenda._(start, end, now.toUtc(), incomplete);
    if (incomplete) return plan;
    for (final row in read.rows) {
      final next = row.agendaNextRun;
      final AgendaGroup group;
      if (row.agendaEnabled == false) {
        group = AgendaGroup.disabled;
      } else if (row.agendaEnabled == null) {
        group = AgendaGroup.unconfirmed;
      } else if (next == null ||
          !next.isAfter(now) ||
          next.difference(read.fetchedAt) > const Duration(days: 366)) {
        group = AgendaGroup.unusable;
      } else if (next.isBefore(start)) {
        group = AgendaGroup.before;
      } else if (!next.isBefore(end)) {
        group = AgendaGroup.after;
      } else {
        group = AgendaGroup.inside;
      }
      final dated =
          group == AgendaGroup.inside ||
          group == AgendaGroup.before ||
          group == AgendaGroup.after;
      (plan._groups[group] ??= []).add((id: row.id, time: dated ? next : null));
    }
    plan._groups.updateAll((kind, group) {
      group.sort((a, b) {
        final when = a.time?.compareTo(b.time!) ?? 0;
        return when != 0 ? when : a.id.compareTo(b.id);
      });
      return List.unmodifiable(group);
    });
    return plan;
  }
}
