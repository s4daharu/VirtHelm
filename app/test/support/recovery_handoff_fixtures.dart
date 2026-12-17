import 'package:virthelm/core/models.dart';

final handoffObservation = DateTime.utc(2026, 7, 2, 12);

GuestRestorePlanPreflight handoffPlan({
  bool complete = true,
  bool sourceVisible = true,
  RestoreSourceGrant sourceVmBackup = RestoreSourceGrant.reported,
  RestoreSourceGrant sourceStorageAccess = RestoreSourceGrant.reported,
  bool storageReadComplete = true,
  bool canAllocate = true,
  bool matchingNode = true,
  DateTime? sourceDate,
  String kind = 'qemu',
  int destination = 901,
  List<String> blockers = const [],
}) => GuestRestorePlanPreflight(
  sourceArchive: GuestBackupArchive(
    node: matchingNode ? 'private-node' : 'other-private-node',
    storage: 'private-source',
    volid: 'private-source:backup/private-archive',
    kind: kind,
    vmid: 101,
    createdAt: sourceDate ?? DateTime.utc(2026, 7, 1, 7),
  ),
  targetNode: 'private-node',
  targetStorage: 'private-target',
  targetVmid: destination,
  status: complete
      ? GuestRestorePlanStatus.preflightComplete
      : GuestRestorePlanStatus.blocked,
  sourceArchiveVisible: sourceVisible,
  sourceVmBackup: sourceVmBackup,
  sourceDatastoreAllocateSpace: sourceStorageAccess,
  sourceStorageUsable: true,
  targetNodeOnline: true,
  targetVmidAvailable: true,
  targetStorageUsable: true,
  vmAllocateAvailable: canAllocate,
  datastoreAllocateSpaceAvailable: true,
  storageReadComplete: storageReadComplete,
  blockers: blockers,
);
