import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_maintenance_agenda.dart';
import 'package:virthelm/core/backup_schedule.dart';

void main() {
  final read = DateTime.utc(2026, 12, 18, 23, 58);
  final start = DateTime.utc(2026, 12, 19);
  int seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
  Map<String, Object?> row(String id, num delta) => {
    'id': id,
    'next-run': seconds(start) + delta,
  };
  BackupMaintenanceAgenda? agenda(
    List<Object?> rows, {
    String from = '2026-12-19 00:00',
    String until = '2026-12-19 01:00',
    DateTime? now,
  }) => BackupMaintenanceAgenda.build(
    BackupScheduleInventory.fromRows(rows, fetchedAt: read),
    from,
    until,
    now: now ?? read,
  );

  test('classifies just one next run per job and keeps tied starts', () {
    final result = agenda([
      row('second', 3599),
      row('z', 0),
      row('a', 0),
      {...row('before', -1), 'schedule': 'every minute'},
      row('end', 3600),
      row('later', 4000),
      {...row('disabled', 200), 'enabled': 0},
      {...row('unknown', 256), 'enabled': 'invalid'},
      row('old', -120),
      row('far-future', const Duration(days: 367).inSeconds),
      row('unsafe', 9999999999),
      {'id': 'missing'},
      {'id': 'no-date', 'schedule': '*:*'},
    ])!;
    expect(result.rows(AgendaGroup.inside).map((e) => e.id), [
      'a',
      'z',
      'second',
    ]);
    expect(result.rows(AgendaGroup.inside)[0].time, start);
    expect(result.rows(AgendaGroup.before).single.id, 'before');
    expect(result.rows(AgendaGroup.after).map((e) => e.id), ['end', 'later']);
    expect(result.rows(AgendaGroup.disabled).single.id, 'disabled');
    expect(result.rows(AgendaGroup.unconfirmed).single.id, 'unknown');
    expect(result.rows(AgendaGroup.unusable).map((e) => e.id), [
      'far-future',
      'missing',
      'no-date',
      'old',
      'unsafe',
    ]);
    expect(result.inspectedAt, read);
  });
  test(
    'strict forward UTC interval; start included, end excluded; bounded horizon',
    () {
      expect(agenda([], from: '2026-12-18 23:58'), isNull);
      expect(agenda([], from: '2026-12-18 23:57'), isNull);
      expect(agenda([], from: '2026-12-18 24:00'), isNull);
      expect(agenda([], from: '2026-12-19 00:00Z'), isNull);
      expect(agenda([], until: '2026-12-19 00:00'), isNull);
      expect(agenda([], until: '2026-12-26 00:00:01'), isNull);
      expect(
        agenda([], from: '2027-12-19 00:00', until: '2027-12-19 00:01'),
        isNull,
      );
      expect(agenda([], until: '2026-12-26 00:00'), isNotNull);
      expect(
        agenda([], now: read.subtract(const Duration(seconds: 1))),
        isNull,
      );
      expect(agenda([], now: read.add(const Duration(minutes: 5))), isNull);
    },
  );
  test(
    'unreadable, truncated and scan-limited inventories cannot imply no conflict',
    () {
      final good = row('kept', 1);
      for (final rows in <List<Object?>>[
        [good, {}, row('bad', 2), row('bad', 3)],
        [good, row('KEPT', 1)],
        [good, ...List.generate(128, (i) => row('job-$i', 2))],
        List.filled(2049, good),
      ]) {
        final result = agenda(rows)!;
        expect(result.incomplete, isTrue);
        expect(result.rows(AgendaGroup.inside), isEmpty);
      }
      expect(agenda([])!.incomplete, isFalse);
    },
  );
  test('coerced date/enablement never supply an enabled start estimate', () {
    final result = agenda([
      {'id': 'zero-prefix', 'next-run': '0${seconds(start)}'},
      {'id': 'double', 'enabled': 1.0, 'next-run': seconds(start)},
      {'id': 'canonical-string', 'next-run': '${seconds(start)}'},
      row('canonical-int', 0),
    ])!;
    expect(result.rows(AgendaGroup.inside).map((e) => e.id), [
      'canonical-int',
      'canonical-string',
    ]);
    expect(result.rows(AgendaGroup.unusable).single.id, 'zero-prefix');
    expect(result.rows(AgendaGroup.unconfirmed).single.id, 'double');
  });
}
