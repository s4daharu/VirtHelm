import 'models.dart';

enum BackupStorageCheckStatus { checked, partial, denied, unavailable }

final class BackupStorageCheck {
  const BackupStorageCheck({
    required this.storage,
    required this.status,
    this.hasMatchingArchive = false,
    this.latestAt,
  });

  final String storage;
  final BackupStorageCheckStatus status;
  final bool hasMatchingArchive;
  final DateTime? latestAt;

  factory BackupStorageCheck.fromInventory({
    required String storage,
    required Guest guest,
    required GuestBackupArchiveInventory inventory,
    required DateTime now,
  }) {
    if (inventory.storage != storage) {
      return BackupStorageCheck(
        storage: storage,
        status: BackupStorageCheckStatus.unavailable,
      );
    }
    const limit = 500;
    var partial =
        inventory.truncated ||
        inventory.ignoredRecords > 0 ||
        inventory.archives.length > limit;
    var found = false;
    final timestamps = <String, DateTime?>{};
    final ambiguous = <String>{};
    for (final archive in inventory.archives.take(limit)) {
      if (archive.storage != storage ||
          archive.node != guest.node ||
          archive.vmid != guest.vmid ||
          archive.kind != guest.kind) {
        partial = true;
        continue;
      }
      found = true;
      final timestamp = archive.createdAt;
      final usable =
          timestamp != null &&
          timestamp.millisecondsSinceEpoch > 0 &&
          !timestamp.isAfter(now.add(const Duration(minutes: 5)));
      if (!usable) partial = true;
      if (ambiguous.contains(archive.volid)) continue;
      if (timestamps.containsKey(archive.volid) &&
          timestamps[archive.volid] != (usable ? timestamp : null)) {
        ambiguous.add(archive.volid);
        timestamps.remove(archive.volid);
        partial = true;
      } else {
        timestamps[archive.volid] = usable ? timestamp : null;
      }
    }
    DateTime? latest;
    for (final timestamp in timestamps.values) {
      if (timestamp != null && (latest == null || timestamp.isAfter(latest))) {
        latest = timestamp;
      }
    }
    return BackupStorageCheck(
      storage: storage,
      status: partial
          ? BackupStorageCheckStatus.partial
          : BackupStorageCheckStatus.checked,
      hasMatchingArchive: found,
      latestAt: latest,
    );
  }
}

final class GuestBackupOverview {
  GuestBackupOverview({
    required List<BackupStorageCheck> checks,
    required this.eligibleCount,
    required this.discoveryLimited,
  }) : checks = List.unmodifiable(checks);

  static const maxStorages = 6;
  final List<BackupStorageCheck> checks;
  final int eligibleCount;
  final bool discoveryLimited;

  int get uncheckedCount => eligibleCount - checks.length;

  bool get partial =>
      discoveryLimited ||
      uncheckedCount > 0 ||
      checks.any((check) => check.status != BackupStorageCheckStatus.checked);

  bool get hasReadableResponse => checks.any(
    (check) =>
        check.status == BackupStorageCheckStatus.checked ||
        check.status == BackupStorageCheckStatus.partial,
  );

  bool get hasMatchingArchive =>
      checks.any((check) => check.hasMatchingArchive);

  List<BackupStorageCheck> get newestVisible {
    DateTime? latest;
    final newest = <BackupStorageCheck>[];
    for (final check in checks) {
      final observed = check.latestAt;
      if (observed == null) continue;
      if (latest == null || observed.isAfter(latest)) {
        latest = observed;
        newest.clear();
      }
      if (observed.isAtSameMomentAs(latest)) newest.add(check);
    }
    return List.unmodifiable(newest);
  }
}
