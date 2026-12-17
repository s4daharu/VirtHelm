import 'models.dart';
import 'restore_test_record.dart';

enum RecoveryHandoffKind {
  qemu('QEMU VM'),
  lxc('LXC container');

  const RecoveryHandoffKind(this.label);
  final String label;
}

/// Deliberately redacted, transient information for a human review checklist.
/// Not a reservation, proof of archive integrity, or authorization to restore.
final class RecoveryHandoff {
  const RecoveryHandoff._({
    required this.kind,
    required this.sourceVmid,
    required this.targetVmid,
    required this.observedAt,
    required this.archiveCreatedAt,
    required this.reportedTest,
  });

  static const displayLifetime = Duration(minutes: 5);

  final RecoveryHandoffKind kind;
  final int sourceVmid;
  final int targetVmid;
  final DateTime observedAt;
  final DateTime? archiveCreatedAt;
  final RestoreTestRecord? reportedTest;

  DateTime get expiresAt => observedAt.add(displayLifetime);

  bool canDisplayAt(DateTime now) =>
      !now.isBefore(observedAt) && now.isBefore(expiresAt);

  /// The caller must still own the live preflight scope. A report, if supplied,
  /// must come from the current exact-archive report lookup, not another guest.
  static RecoveryHandoff? fromPreflight({
    required GuestRestorePlanPreflight plan,
    required DateTime observedAt,
    required DateTime now,
    RestoreTestRecord? reportedTest,
  }) {
    final source = plan.sourceArchive;
    final utcObserved = observedAt.toUtc();
    final request = GuestRestorePlanRequest(
      targetNode: plan.targetNode,
      targetVmid: plan.targetVmid,
      targetStorage: plan.targetStorage,
    );
    final kind = switch (source.kind) {
      'qemu' => RecoveryHandoffKind.qemu,
      'lxc' => RecoveryHandoffKind.lxc,
      _ => null,
    };
    final sourcePrefix = '${source.storage}:';
    if (utcObserved.millisecondsSinceEpoch <= 0 ||
        now.isBefore(utcObserved) ||
        now.difference(utcObserved) >= displayLifetime ||
        !request.isValid ||
        !Node.isExactTargetName(plan.targetNode) ||
        plan.targetStorage != plan.targetStorage.trim() ||
        source.node != plan.targetNode ||
        source.vmid < 100 ||
        source.vmid > 999999999 ||
        source.vmid == plan.targetVmid ||
        kind == null ||
        !RegExp(
          r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$',
        ).hasMatch(source.storage) ||
        !source.volid.startsWith(sourcePrefix) ||
        source.volid.length <= sourcePrefix.length ||
        source.volid.length > 512 ||
        !plan.preflightComplete ||
        plan.blockers.isNotEmpty ||
        !plan.sourceArchiveVisible ||
        !plan.sourceStorageUsable ||
        !plan.targetNodeOnline ||
        !plan.targetVmidAvailable ||
        !plan.targetStorageUsable ||
        !plan.vmAllocateAvailable ||
        !plan.datastoreAllocateSpaceAvailable ||
        !plan.storageReadComplete) {
      return null;
    }

    final archivedAt = canReportRestoreTest(source, now: utcObserved)
        ? source.createdAt!.toUtc()
        : null;
    final report =
        archivedAt != null &&
            reportedTest != null &&
            restoreTestDayError(reportedTest.day, source, now: utcObserved) ==
                null
        ? reportedTest
        : null;
    return RecoveryHandoff._(
      kind: kind,
      sourceVmid: source.vmid,
      targetVmid: plan.targetVmid,
      observedAt: utcObserved,
      archiveCreatedAt: archivedAt,
      reportedTest: report,
    );
  }
}
