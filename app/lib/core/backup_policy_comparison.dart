import 'backup_schedule.dart';

/// Cross-job comparison of one accepted, bounded schedule configuration read.
/// A shared identifier does not establish a shared device or guest set.
final class BackupPolicyComparison {
  BackupPolicyComparison.fromSchedules(BackupScheduleInventory inventory)
    : partial =
          inventory.scanLimited || inventory.skipped > 0 || inventory.truncated,
      unassignedJobs = inventory.rows
          .where((row) => row.storage == null)
          .length,
      groups = _groups(inventory);

  final bool partial;
  final int unassignedJobs;
  final List<BackupPolicyGroup> groups;

  static List<BackupPolicyGroup> _groups(BackupScheduleInventory inventory) {
    final named = <String, List<BackupSchedule>>{};
    for (final job in inventory.rows) {
      final id = job.storage;
      if (id != null) (named[id] ??= []).add(job);
    }
    return List.unmodifiable([
      for (final key in named.keys.toList()..sort())
        BackupPolicyGroup._(key, named[key]!, inventory.fetchedAt),
    ]);
  }
}

final class BackupPolicyGroup {
  BackupPolicyGroup._(
    this.storage,
    List<BackupSchedule> rows,
    DateTime readAt,
  ) {
    final policies = <String, List<String>>{};
    final starts = <DateTime, List<String>>{};
    final noRule = <String>[],
        badRule = <String>[],
        off = <String>[],
        unclear = <String>[];
    var noEstimate = 0;
    for (final job in rows.toList()..sort((a, b) => a.id.compareTo(b.id))) {
      if (job.enabled != true) {
        (job.enabled == false ? off : unclear).add(job.id);
        continue;
      }
      switch (job.retentionKind) {
        case BackupRetentionKind.notReported:
          noRule.add(job.id);
        case BackupRetentionKind.unreadable:
          badRule.add(job.id);
        case BackupRetentionKind.explicit:
          final label = [
            for (final key in BackupSchedule.retentionKeys)
              if (job.retention[key] case final count?)
                if (key == 'keep-all')
                  'Keep all'
                else
                  '$count ${key.substring(5)}',
          ].join(' · ');
          (policies[label] ??= []).add(job.id);
      }
      final next = job.nextRun;
      if (next == null || !next.isAfter(readAt)) {
        noEstimate++;
      } else {
        (starts[next.toUtc()] ??= []).add(job.id);
      }
    }
    overrides = Map.unmodifiable({
      for (final k in policies.keys.toList()..sort())
        k: List<String>.unmodifiable(policies[k]!),
    });
    equalStarts = Map.unmodifiable({
      for (final k in starts.keys.toList()..sort())
        if (starts[k]!.length > 1) k: List<String>.unmodifiable(starts[k]!),
    });
    noOverride = List.unmodifiable(noRule);
    unreadable = List.unmodifiable(badRule);
    disabled = List.unmodifiable(off);
    unknownEnabled = List.unmodifiable(unclear);
    withoutFutureEstimate = noEstimate;
  }

  final String storage;
  late final Map<String, List<String>> overrides;
  late final Map<DateTime, List<String>> equalStarts;
  late final List<String> noOverride, unreadable, disabled, unknownEnabled;
  late final int withoutFutureEstimate;
}
