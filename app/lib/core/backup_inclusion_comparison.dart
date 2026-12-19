import 'backup_schedule.dart';

enum BackupInclusionChange { newlyReported, notReportedAgain, counts }

typedef BackupInclusionCounts = ({int included, int excluded});
typedef BackupInclusionDelta = ({
  int vmid,
  String kind,
  BackupInclusionChange change,
  BackupInclusionCounts? before,
  BackupInclusionCounts? after,
});

/// Describes two bounded API observations, never guest history or disk identity.
final class BackupInclusionComparison {
  const BackupInclusionComparison._(
    this.changes,
    this.unresolvedKinds,
    this.unavailableCounts,
  );

  final List<BackupInclusionDelta> changes;
  final int unresolvedKinds;
  final int unavailableCounts;

  static bool canMark(BackupScheduleCoverage read) =>
      !read.scanLimited && !read.truncated && read.skipped == 0;

  static BackupInclusionCounts? _counts(BackupCoverageGuest? guest) {
    final volumes = guest?.volumes;
    if (volumes == null || volumes.truncated || volumes.unreadable != 0) {
      return null;
    }
    return (included: volumes.included, excluded: volumes.excluded);
  }

  static BackupInclusionComparison? between(
    BackupScheduleCoverage before,
    BackupScheduleCoverage after,
  ) {
    if (!canMark(before) || !canMark(after)) return null;
    final earlier = {for (final row in before.guests) row.vmid: row};
    final later = {for (final row in after.guests) row.vmid: row};
    final ids = {...earlier.keys, ...later.keys}.toList()..sort();
    final changes = <BackupInclusionDelta>[];
    var unresolved = 0;
    var unreadable = 0;
    for (final id in ids) {
      final previous = earlier[id];
      final current = later[id];
      final kind = (current ?? previous!).kind;
      if ((kind != 'qemu' && kind != 'lxc') ||
          (previous != null && previous.kind != kind)) {
        unresolved++;
        continue;
      }
      final beforeCounts = _counts(previous);
      final afterCounts = _counts(current);
      final BackupInclusionChange change;
      if (previous == null) {
        change = BackupInclusionChange.newlyReported;
      } else if (current == null) {
        change = BackupInclusionChange.notReportedAgain;
      } else {
        if (beforeCounts == null || afterCounts == null) {
          unreadable++;
          continue;
        }
        if (beforeCounts == afterCounts) continue;
        change = BackupInclusionChange.counts;
      }
      changes.add((
        vmid: id,
        kind: kind,
        change: change,
        before: beforeCounts,
        after: afterCounts,
      ));
    }
    return BackupInclusionComparison._(
      List.unmodifiable(changes),
      unresolved,
      unreadable,
    );
  }
}
