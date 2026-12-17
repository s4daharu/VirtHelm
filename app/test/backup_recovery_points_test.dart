import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_recovery_points.dart';
import 'package:virthelm/core/models.dart';

const _guest = Guest(
  node: 'pve1',
  vmid: 101,
  kind: 'qemu',
  name: 'Synthetic guest',
  status: 'stopped',
);

DateTime _day(int day) => DateTime.utc(2026, 1, day);

GuestBackupArchive _archive(
  String suffix,
  DateTime? date, {
  String storage = 'backup',
  String node = 'pve1',
  String? volid,
}) => GuestBackupArchive(
  node: node,
  storage: storage,
  volid: volid ?? '$storage:backup/vzdump-qemu-101-$suffix.vma.zst',
  kind: 'qemu',
  vmid: 101,
  createdAt: date,
);

BackupRecoveryPoints _points(
  List<GuestBackupArchive> archives, {
  bool truncated = false,
}) => BackupRecoveryPoints.fromInventory(
  guest: _guest,
  inventory: GuestBackupArchiveInventory(
    storage: 'backup',
    archives: archives,
    truncated: truncated,
  ),
  observedAt: _day(10),
);

void main() {
  test('point dates are sorted and equal dates count once', () {
    final result = _points([
      _archive('last', _day(9)),
      _archive('first', _day(2)),
      _archive('middle', _day(6)),
      _archive('middle', _day(6).toLocal()),
      _archive('middle-copy', _day(6)),
    ]);

    expect(result.pointCount, 3);
    expect(result.oldest, _day(2));
    expect(result.newest, _day(9));
    expect(result.longestGap, (earlier: _day(2), later: _day(6)));
    expect(result.partial, isFalse);
  });

  test(
    'scope mismatch, ambiguous volumes and unreliable dates are excluded',
    () {
      final result = _points([
        _archive('kept', _day(4)),
        _archive('kept-copy', _day(4)),
        _archive('conflict', _day(1)),
        _archive('conflict', _day(9)),
        _archive('conflict', _day(1)),
        _archive('conflict-with-null', null),
        _archive('conflict-with-null', _day(3)),
        _archive('null', null),
        _archive('zero', DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
        _archive('future', _day(11)),
        _archive('wrong-node', _day(1), node: 'pve2'),
        _archive('wrong-store', _day(1), storage: 'other'),
        _archive(
          'wrong-volume-prefix',
          _day(1),
          volid: 'other:backup/vzdump-qemu-101-wrong.vma.zst',
        ),
      ]);

      expect(result.pointCount, 1);
      expect(result.oldest, _day(4));
      expect(result.newest, _day(4));
      expect(result.longestGap, isNull);
      expect(result.undatedVolumeCount, 3);
      expect(result.conflictingVolumeCount, 2);
      expect(result.unusableRowCount, 3);
      expect(result.partial, isTrue);
    },
  );

  test('zero or one dated point has no interval', () {
    final empty = _points([]);
    expect(empty.pointCount, 0);
    expect(empty.oldest, isNull);
    expect(empty.newest, isNull);
    expect(empty.longestGap, isNull);
    expect(empty.partial, isFalse);
    final one = _points([_archive('snapshot', _day(2))], truncated: true);
    expect(one.longestGap, isNull);
    expect(one.partial, isTrue);
  });

  test('the earliest tied interval wins and input work remains bounded', () {
    final tied = _points([
      _archive('consecutive-three', _day(6)),
      _archive('consecutive-one', _day(2)),
      _archive('consecutive-two', _day(4)),
    ]);
    expect(tied.longestGap, (earlier: _day(2), later: _day(4)));

    final bounded = _points([
      for (var i = 0; i < 500; i++) _archive('cached-$i', _day(8)),
      _archive('beyond-cap', _day(1)),
    ]);
    expect(bounded.pointCount, 1);
    expect(bounded.oldest, _day(8));
    expect(bounded.longestGap, isNull);
    expect(bounded.partial, isTrue);
  });
}
