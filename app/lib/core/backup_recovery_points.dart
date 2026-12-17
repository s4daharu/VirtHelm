import 'models.dart';

typedef BackupRecoveryGap = ({DateTime earlier, DateTime later});

/// A local description of distinct reported dates within one archive listing.
/// It does not assess expected backup frequency, retention, or recoverability.
final class BackupRecoveryPoints {
  const BackupRecoveryPoints._({
    required this.pointCount,
    required this.undatedVolumeCount,
    required this.conflictingVolumeCount,
    required this.unusableRowCount,
    required this.partial,
    required this.oldest,
    required this.newest,
    required this.longestGap,
  });

  static const _maxRows = 500;

  final int pointCount;
  final int undatedVolumeCount;
  final int conflictingVolumeCount;
  final int unusableRowCount;
  final bool partial;
  final DateTime? oldest;
  final DateTime? newest;
  final BackupRecoveryGap? longestGap;

  factory BackupRecoveryPoints.fromInventory({
    required Guest guest,
    required GuestBackupArchiveInventory inventory,
    required DateTime observedAt,
  }) {
    final timesByVolume = <String, DateTime?>{};
    final conflicts = <String>{};
    var unusableRows = 0;
    final prefix = '${inventory.storage}:';
    for (final archive in inventory.archives.take(_maxRows)) {
      final volid = archive.volid;
      if (archive.node != guest.node ||
          archive.kind != guest.kind ||
          archive.vmid != guest.vmid ||
          archive.storage != inventory.storage ||
          volid != volid.trim() ||
          !volid.startsWith(prefix) ||
          volid.length <= prefix.length ||
          volid.length > 512) {
        unusableRows++;
        continue;
      }
      if (conflicts.contains(volid)) continue;
      final created = archive.createdAt?.toUtc();
      if (timesByVolume.containsKey(volid) && timesByVolume[volid] != created) {
        // A later duplicate must not revive a conflicting volume.
        timesByVolume.remove(volid);
        conflicts.add(volid);
      } else {
        timesByVolume[volid] = created;
      }
    }

    final usableDates = <DateTime>{};
    var undated = 0;
    for (final date in timesByVolume.values) {
      if (date == null ||
          date.millisecondsSinceEpoch <= 0 ||
          date.isAfter(observedAt)) {
        undated++;
      } else {
        usableDates.add(date);
      }
    }

    final dates = usableDates.toList()..sort();
    BackupRecoveryGap? longest;
    var largest = Duration.zero;
    for (var index = 1; index < dates.length; index++) {
      final earlier = dates[index - 1];
      final later = dates[index];
      final interval = later.difference(earlier);
      if (interval > largest) {
        longest = (earlier: earlier, later: later);
        largest = interval;
      }
    }
    return BackupRecoveryPoints._(
      pointCount: dates.length,
      undatedVolumeCount: undated,
      conflictingVolumeCount: conflicts.length,
      unusableRowCount: unusableRows,
      partial:
          inventory.incomplete ||
          inventory.archives.length > _maxRows ||
          unusableRows > 0 ||
          undated > 0 ||
          conflicts.isNotEmpty,
      oldest: dates.firstOrNull,
      newest: dates.lastOrNull,
      longestGap: longest,
    );
  }
}
