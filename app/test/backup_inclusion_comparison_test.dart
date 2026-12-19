import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_inclusion_comparison.dart';
import 'package:virthelm/core/backup_schedule.dart';

Map<String, Object?> row(int id, String kind, [List<Object?>? children]) => {
  'id': id,
  'type': kind,
  'children': ?children,
};

Map<String, Object> volume(String id, int included) => {
  'id': id,
  'included': included,
};

void main() {
  BackupInclusionComparison? compare(
    List<Object?> before,
    List<Object?> after,
  ) => BackupInclusionComparison.between(
    BackupScheduleCoverage.fromRows(before),
    BackupScheduleCoverage.fromRows(after),
  );

  test('compares exact typed IDs and only changed usable volume counts', () {
    final result = compare(
      [
        row(101, 'qemu', [volume('scsi0', 1)]),
        row(102, 'lxc'),
        row(104, 'qemu', [volume('scsi0', 1)]),
        row(105, 'qemu', [volume('scsi0', 1)]),
      ],
      [
        row(103, 'lxc'),
        row(101, 'qemu', [volume('scsi0', 0)]),
        row(104, 'qemu', [volume('different-disk', 1)]),
        row(105, 'lxc', [volume('rootfs', 0)]),
      ],
    )!;
    expect(result.changes.map((row) => (row.vmid, row.change)), [
      (101, BackupInclusionChange.counts),
      (102, BackupInclusionChange.notReportedAgain),
      (103, BackupInclusionChange.newlyReported),
    ]);
    expect(result.changes.first.before, (included: 1, excluded: 0));
    expect(result.changes.first.after, (included: 0, excluded: 1));
    expect(result.unresolvedKinds, 1);
    expect(result.unavailableCounts, 0);
  });

  test('unknown types and incomplete counts stay separate from deltas', () {
    final result = compare(
      [
        row(101, 'qemu', [volume('a', 1), volume('a', 0)]),
        row(102, 'unknown'),
        row(103, 'unknown'),
        row(105, 'lxc'),
        row(106, 'qemu', [for (var i = 0; i < 65; i++) volume('config-$i', 0)]),
        row(107, 'qemu', [
          for (var i = 0; i < 257; i++) volume('config-$i', 0),
        ]),
      ],
      [
        row(101, 'qemu', [volume('a', 0)]),
        row(102, 'lxc', []),
        row(104, 'unknown'),
        row(105, 'lxc', []),
        row(106, 'qemu', [volume('a', 1)]),
        row(107, 'qemu', [volume('a', 1)]),
      ],
    )!;
    expect(result.changes, isEmpty);
    expect(result.unresolvedKinds, 3);
    expect(result.unavailableCounts, 4);
  });

  test(
    'does not compare truncated, duplicate, malformed or oversized lists',
    () {
      final complete = [row(101, 'qemu')];
      for (final partial in [
        [row(102, 'qemu'), null],
        [row(101, 'qemu'), row(101, 'lxc')],
        [for (var i = 0; i < 201; i++) row(100 + i, 'qemu')],
        List<Object?>.filled(2049, row(101, 'qemu')),
      ]) {
        expect(compare(complete, partial), isNull);
        expect(compare(partial, complete), isNull);
      }
      expect(compare([], [])!.changes, isEmpty);
    },
  );
}
