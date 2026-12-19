import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/recovery_window.dart';
import 'package:virthelm/core/restore_test_record.dart';

final guest = Guest.fromResource({
  'node': 'pve1',
  'vmid': 101,
  'type': 'qemu',
  'name': 'one',
  'status': 'running',
});
final observed = DateTime.utc(2024, 3, 4);
final incident = DateTime.utc(2024, 3, 1, 12);
GuestBackupArchive archive(
  String id,
  DateTime? at, {
  String node = 'pve1',
  int? size,
  String? volid,
}) => GuestBackupArchive(
  node: node,
  vmid: 101,
  kind: 'qemu',
  storage: 'backup',
  volid: volid ?? 'backup:backup/vzdump-qemu-101-$id.vma.zst',
  createdAt: at,
  sizeBytes: size,
);
PveRecoveryWindowSource? source(
  List<GuestBackupArchive> archives, {
  Map<GuestBackupArchive, RestoreTestRecord> reports = const {},
  bool truncated = false,
}) => PveRecoveryWindowSource.fromListing(
  guest: guest,
  listing: GuestBackupArchiveInventory(
    storage: 'backup',
    archives: archives,
    truncated: truncated,
  ),
  observedAt: observed,
  reviewedAt: DateTime.utc(2024, 3, 5),
  reports: reports,
);

void main() {
  test('both endpoints and tied archives stay distinct with exact reports', () {
    final a = archive('start', incident.subtract(const Duration(minutes: 60)));
    final b = archive('end', incident),
        c = archive('tied', incident),
        before = archive(
          'before',
          a.createdAt!.subtract(const Duration(seconds: 1)),
        ),
        after = archive('after', incident.add(const Duration(seconds: 1)));
    const failed = (day: '2024-03-02', outcome: RestoreTestOutcome.failed);
    final result = source(
      [before, b, after, c, a],
      reports: {c: failed},
    )!.compare(incident, 60)!;
    expect(result.start, a.createdAt);
    expect(result.rows.map((row) => row.volume), [b.volid, c.volid, a.volid]);
    expect(result.rows.map((row) => row.report), [null, failed, null]);
    expect(result.rows.map((row) => row.age.inSeconds), [0, 0, 3600]);
  });
  test(
    'canonical PVE files and PBS snapshots do not borrow path identities',
    () {
      final path = 'backup:backup/';
      expect(
        source([
          archive('pbs', incident, volid: '${path}vm/101/2024-03-01T12:00:00Z'),
        ]),
        isNotNull,
      );
      for (final suffix in [
        'ct/999/vzdump-qemu-101-test.vma.zst',
        'vm/101/vzdump-qemu-101-test.vma.zst',
        '../vzdump-qemu-101-test.vma.zst',
        'dir/../vzdump-qemu-101-test.vma.zst',
        'vm/101/2024-02-31T00:00:00Z',
        'vm/101',
        'vm/101/2024-03-01T12:00:00Z/foo',
        'vzdump-qemu-101-test.log',
        'vzdump-qemu-101-test.vma.zst\u202e',
      ]) {
        expect(
          source([archive('bad', incident, volid: '$path$suffix')]),
          isNull,
          reason: suffix,
        );
      }
    },
  );
  test(
    'exact local report reviewed after UTC midnight stays attached only to matching archive',
    () {
      final old = archive('same', incident, size: 12);
      final changed = archive('same', incident, size: 17);
      const report = (day: '2024-03-05', outcome: RestoreTestOutcome.appPassed);
      final result = source(
        [old],
        reports: {old: report},
      )!.compare(incident, 1)!;
      expect(result.rows.single.report, report);
      expect(
        source(
          [changed],
          reports: {old: report},
        )!.compare(incident, 1)!.rows.single.report,
        isNull,
      );
    },
  );
  test(
    'incomplete ambiguous wrong-guest or invalid dated evidence is withheld',
    () {
      final a = archive('a', incident);
      expect(source([a], truncated: true), isNull);
      for (final rows in [
        [a, a],
        [archive('a', null)],
        [archive('a', observed.add(const Duration(seconds: 1)))],
        [archive('a', incident, node: 'other')],
        [
          archive(
            'a',
            incident,
            volid: 'backup:backup/vzdump-lxc-101-other.tar',
          ),
        ],
        [archive('a', incident, size: -1)],
        List.filled(501, a),
      ]) {
        expect(source(rows), isNull);
      }
    },
  );
  test(
    'strict retrospective incident and bounded objective with no extrapolation',
    () {
      final s = source([])!;
      for (final value in [0, -1, 43201]) {
        expect(s.compare(incident, value), isNull);
      }
      expect(s.compare(observed.add(const Duration(seconds: 1)), 1), isNull);
      expect(s.compare(incident, 43200)!.rows, isEmpty);
      for (final v in ['0', '1.5', '0001', '-1', '43201', ' 1', '1e2', '2\n']) {
        expect(parseRecoveryWindowMinutes(v), isNull);
      }
      expect(parseRecoveryWindowMinutes('43200'), 43200);
      expect(parseRecoveryWindowMinutes('1'), 1);
    },
  );
}
