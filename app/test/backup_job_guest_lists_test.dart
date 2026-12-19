import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_schedule.dart';
import 'package:virthelm/core/backup_job_guest_lists.dart';

void main() {
  final now = DateTime.utc(2026, 12, 19);
  BackupScheduleInventory roster(List<Object?> rows) =>
      BackupScheduleInventory.fromRows(rows, fetchedAt: now);
  final jobs = roster([
    {'id': 'a'},
    {'id': 'b'},
  ]);
  BackupJobGuestRead read(BackupSchedule job, List<Object?> rows) => (
    job: job,
    acceptedAt: now,
    coverage: BackupScheduleCoverage.fromRows(rows),
  );
  Map<String, Object> guest(int id, String type) => {'id': id, 'type': type};
  test('guest rows are separated by exact VMID/type, not by their disks', () {
    final report = BackupJobGuestLists.compare(
      jobs,
      read(jobs.rows[0], [guest(101, 'qemu'), guest(103, 'lxc')]),
      read(jobs.rows[1], [guest(102, 'lxc'), guest(101, 'qemu')]),
    );
    expect(report?.map((e) => (e.id, e.kind, e.where)), [
      (101, 'qemu', GuestListPresence.both),
      (102, 'lxc', GuestListPresence.onlyB),
      (103, 'lxc', GuestListPresence.onlyA),
    ]);
    expect(
      BackupJobGuestLists.compare(
        jobs,
        read(jobs.rows[0], []),
        read(jobs.rows[1], []),
      ),
      isEmpty,
    );
  });
  test(
    'incomplete and aliased job rosters cannot support comparison, including tail claims',
    () {
      for (final rows in <List<Object?>>[
        [
          {'id': 'a'},
          {'id': 'A'},
        ],
        [
          {'id': 'a'},
          {'id': 'b'},
          null,
        ],
        [
          {'id': 'b'},
          ...List.generate(127, (i) => {'id': 'a$i'}),
          {'id': 'b'},
        ],
        List.filled(2049, null),
        [
          {'id': 'b'},
        ],
      ]) {
        expect(BackupJobGuestLists.canChoose(roster(rows)), isFalse);
      }
      final other = roster([
        {'id': 'a'},
        {'id': 'b'},
      ]);
      expect(
        BackupJobGuestLists.compare(
          jobs,
          read(other.rows[0], []),
          read(jobs.rows[1], []),
        ),
        isNull,
      );
      expect(
        BackupJobGuestLists.compare(
          jobs,
          read(jobs.rows[0], []),
          read(jobs.rows[0], []),
        ),
        isNull,
      );
    },
  );
  test(
    'rejects unknown, cross-kind, malformed and tail-disputed guest identities',
    () {
      for (final rows in <List<Object?>>[
        [guest(101, 'unknown')],
        [guest(101, 'lxc')],
        [null],
        [guest(101, 'qemu'), guest(101, 'qemu')],
        [
          ...List.generate(200, (i) => guest(100 + i, 'qemu')),
          guest(101, 'qemu'),
        ],
        List.filled(2049, null),
      ]) {
        expect(
          BackupJobGuestLists.compare(
            jobs,
            read(jobs.rows[0], [guest(101, 'qemu')]),
            read(jobs.rows[1], rows),
          ),
          isNull,
        );
      }
    },
  );
}
