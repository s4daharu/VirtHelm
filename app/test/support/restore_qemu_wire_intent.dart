import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/restore_archive_config.dart';

typedef QemuRestoreSourceSample = ({
  String manager,
  String qemuServer,
  String storage,
  String common,
  String guestCommon,
});

// Comparison only. Source sample versions from pinned upstream changelogs,
// not an attested installable or supported PVE package tuple.
const _reviewedSample = (
  manager: '9.2.0',
  qemuServer: '9.1.15',
  storage: '9.1.5',
  common: '9.1.12',
  guestCommon: '6.0.3',
);

/// Identity of one synthetic review. Not a trusted cluster or connection.
final class QemuRestoreFixtureScope {}

typedef QemuRestoreFixtureObservation = ({
  QemuRestoreFixtureScope scope,
  int sequence,
  QemuRestoreSourceSample? sample,
  GuestRestorePlanPreflight preflight,
  StoragePool sourceStorage,
  StoragePool targetStorage,
});

/// List entries are still distinct before a map could discard duplicates.
typedef QemuRestoreFixtureField = ({String name, Object? value});

enum QemuRestoreWireVerdict {
  observationMismatch,
  unsupportedSourceSample,
  unusablePreflight,
  fieldMismatch,
  matchesSourceSample,
}

/// Offline comparison of pre-supplied arguments. Returns no request, command,
/// serialized payload or approval. Matching names and metadata does not prove
/// the archive bytes, isolation, capacity, installed code or recoverability.
QemuRestoreWireVerdict validateQemuRestoreFixtureIntent({
  required QemuRestoreFixtureScope currentScope,
  required QemuRestoreFixtureObservation reviewed,
  required QemuRestoreFixtureObservation reobserved,
  required String candidateNode,
  required List<QemuRestoreFixtureField> fields,
}) {
  if (!identical(reviewed.scope, currentScope) ||
      !identical(reobserved.scope, currentScope) ||
      reviewed.sequence < 0 ||
      reobserved.sequence <= reviewed.sequence ||
      identical(reviewed.preflight, reobserved.preflight)) {
    return QemuRestoreWireVerdict.observationMismatch;
  }
  if (reviewed.sample != _reviewedSample ||
      reobserved.sample != _reviewedSample) {
    return QemuRestoreWireVerdict.unsupportedSourceSample;
  }
  if (!_complete(reviewed) || !_complete(reobserved)) {
    return QemuRestoreWireVerdict.unusablePreflight;
  }
  final plan = reviewed.preflight;
  if (_planIdentity(plan) != _planIdentity(reobserved.preflight)) {
    return QemuRestoreWireVerdict.observationMismatch;
  }
  if (candidateNode != plan.targetNode || fields.length != 3) {
    return QemuRestoreWireVerdict.fieldMismatch;
  }
  final seen = <String>{};
  for (final field in fields) {
    if (!seen.add(field.name)) return QemuRestoreWireVerdict.fieldMismatch;
    final value = field.value;
    final matches = switch (field.name) {
      'vmid' => value is int && value == plan.targetVmid,
      'archive' => value is String && value == plan.sourceArchive.volid,
      'storage' => value is String && value == plan.targetStorage,
      _ => false,
    };
    if (!matches) return QemuRestoreWireVerdict.fieldMismatch;
  }
  return QemuRestoreWireVerdict.matchesSourceSample;
}

final _storageName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

bool _complete(QemuRestoreFixtureObservation observation) {
  final plan = observation.preflight;
  final source = plan.sourceArchive;
  final targetId = plan.targetVmid;
  return source.kind == 'qemu' &&
      source.node == plan.targetNode &&
      supportsRestoreArchiveConfig(source) &&
      source.volid.endsWith('.vma.zst') &&
      const {null, 'vma', 'vma.zst'}.contains(source.format) &&
      (source.createdAt?.millisecondsSinceEpoch ?? 0) > 0 &&
      (source.sizeBytes ?? 0) > 0 &&
      targetId >= 100 &&
      targetId <= 999999999 &&
      targetId != source.vmid &&
      _storageName.hasMatch(plan.targetStorage) &&
      _observedDirectory(
        observation.sourceStorage,
        node: source.node,
        storage: source.storage,
        content: 'backup',
      ) &&
      _observedDirectory(
        observation.targetStorage,
        node: plan.targetNode,
        storage: plan.targetStorage,
        content: 'images',
      ) &&
      plan.preflightComplete &&
      plan.blockers.isEmpty &&
      plan.sourceArchiveVisible &&
      plan.sourceStorageUsable &&
      plan.targetNodeOnline &&
      plan.targetVmidAvailable &&
      plan.targetStorageUsable &&
      plan.vmAllocateAvailable &&
      plan.datastoreAllocateSpaceAvailable &&
      plan.storageReadComplete;
}

bool _observedDirectory(
  StoragePool pool, {
  required String node,
  required String storage,
  required String content,
}) =>
    pool.node == node &&
    pool.id == storage &&
    pool.type == 'dir' &&
    pool.enabled == true &&
    pool.active == true &&
    pool.contentTypes.contains(content);

(String, String, int, String, String?, int?, int?, int, String) _planIdentity(
  GuestRestorePlanPreflight plan,
) {
  final source = plan.sourceArchive;
  // Preconditions already establish that source node == target node and QEMU.
  return (
    plan.targetNode,
    source.storage,
    source.vmid,
    source.volid,
    source.format,
    source.createdAt?.millisecondsSinceEpoch,
    source.sizeBytes,
    plan.targetVmid,
    plan.targetStorage,
  );
}
