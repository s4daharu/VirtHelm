import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/restore_test_coverage.dart';
import 'package:virthelm/core/restore_test_record.dart';

final _guest = Guest.fromResource({
  'node': 'node1',
  'vmid': 101,
  'type': 'qemu',
  'name': 'guest-one',
  'status': 'running',
});

final _observedAt = DateTime.utc(2024, 3, 5);

GuestBackupArchive _archive(
  String name,
  DateTime? created, {
  String node = 'node1',
  String storage = 'backups',
  int? size,
}) => GuestBackupArchive(
  node: node,
  storage: storage,
  volid: '$storage:backup/vzdump-qemu-101-$name.vma.zst',
  kind: 'qemu',
  vmid: 101,
  createdAt: created,
  sizeBytes: size,
);

GuestBackupArchiveInventory _listing(
  List<GuestBackupArchive> archives, {
  bool truncated = false,
}) => GuestBackupArchiveInventory(
  storage: 'backups',
  archives: archives,
  truncated: truncated,
);

RestoreTestCoverage? _review(
  GuestBackupArchiveInventory listing, [
  Map<GuestBackupArchive, RestoreTestRecord> reports = const {},
]) => RestoreTestCoverage.fromListing(
  guest: _guest,
  listing: listing,
  observedAt: _observedAt,
  reports: reports,
);

void main() {
  const passed = (day: '2024-03-05', outcome: RestoreTestOutcome.appPassed);
  const failed = (day: '2024-03-04', outcome: RestoreTestOutcome.failed);
  final newer = _archive('newer', DateTime.utc(2024, 3, 3));
  final older = _archive('older', DateTime.utc(2024, 3, 1));

  test('presence and outcome follow the same archive, not the test date', () {
    final selection = _review(_listing([older, newer]), {older: passed})!;
    expect(selection.archiveCount, 2);
    expect(selection.reportCount, 1);
    expect(selection.newestAt, newer.createdAt);
    expect(selection.newestReport, isNull);
    expect(selection.withoutReports, [newer]);
    final both = _review(_listing([older, newer]), {
      older: passed,
      newer: failed,
    })!;
    expect(both.newestReport, failed);
    expect(both.withoutReports, isEmpty);
  });

  test('equal latest dates show a tied count without picking a result', () {
    final other = _archive('other', newer.createdAt);
    final selection = _review(_listing([newer, other, older]), {
      other: failed,
    })!;
    expect(selection.newestAt, newer.createdAt);
    expect(selection.newestCount, 2);
    expect(selection.reportsAtNewest, 1);
    expect(selection.newestReport, isNull);
  });

  test('incomplete, ambiguous, mis-scoped and undated rows block coverage', () {
    for (final listing in [
      _listing([newer], truncated: true),
      _listing(List.filled(501, newer)),
      _listing([newer, newer]),
      _listing([newer, _archive('newer', newer.createdAt, size: 500)]),
      _listing([newer, _archive('wrong', newer.createdAt, node: 'other')]),
      _listing([newer, _archive('wrong', newer.createdAt, storage: 'other')]),
      _listing([newer, _archive('undated', null)]),
      _listing([newer, _archive('future', DateTime.utc(2024, 3, 6))]),
      _listing([newer, _archive('invalid', DateTime.utc(1970))]),
    ]) {
      expect(_review(listing, {newer: passed}), isNull);
    }
    final empty = _review(_listing([]))!;
    expect(empty.archiveCount, 0);
    expect(empty.newestAt, isNull);
    expect(empty.withoutReports, isEmpty);
  });

  test('reused volume path with changed reported size has no old report', () {
    final replacement = _archive('newer', newer.createdAt, size: 123);
    final selection = _review(_listing([replacement]), {newer: passed})!;
    expect(selection.reportCount, 0);
    expect(selection.withoutReports, [replacement]);
  });
}
