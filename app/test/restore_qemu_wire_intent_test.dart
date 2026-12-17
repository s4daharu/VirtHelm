import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';

import 'support/restore_qemu_wire_intent.dart';

const _sample = (
  manager: '9.2.0',
  qemuServer: '9.1.15',
  storage: '9.1.5',
  common: '9.1.12',
  guestCommon: '6.0.3',
);
const _volume = 'archive:backup/vzdump-qemu-101-2026_01_01-00_00_00.vma.zst';
const _fields = <QemuRestoreFixtureField>[
  (name: 'vmid', value: 901),
  (name: 'archive', value: _volume),
  (name: 'storage', value: 'target'),
];

QemuRestoreFixtureObservation _observation(
  QemuRestoreFixtureScope scope, {
  int sequence = 1,
  QemuRestoreSourceSample? sample = _sample,
  String sourceNode = 'lab',
  String targetNode = 'lab',
  String sourceKind = 'qemu',
  int targetVmid = 901,
  String volume = _volume,
  int? size = 8192,
  int? time = 1767225600,
  String? format = 'vma.zst',
  String sourceBackend = 'dir',
  String targetBackend = 'dir',
  bool sourceStorageActive = true,
  bool targetSupportsImages = true,
  bool targetAvailable = true,
  bool targetVmidAllowed = true,
  bool targetStorageAllowed = true,
  RestoreSourceGrant sourcePermission = RestoreSourceGrant.reported,
  RestoreSourceGrant sourceStoragePermission = RestoreSourceGrant.reported,
  List<String> blockers = const [],
}) => (
  scope: scope,
  sequence: sequence,
  sample: sample,
  sourceStorage: StoragePool(
    node: sourceNode,
    id: 'archive',
    type: sourceBackend,
    enabled: true,
    active: sourceStorageActive,
    contentTypes: const ['backup'],
  ),
  targetStorage: StoragePool(
    node: targetNode,
    id: 'target',
    type: targetBackend,
    enabled: true,
    active: true,
    contentTypes: targetSupportsImages ? const ['images'] : const ['rootdir'],
  ),
  preflight: GuestRestorePlanPreflight(
    sourceArchive: GuestBackupArchive(
      node: sourceNode,
      storage: 'archive',
      volid: volume,
      kind: sourceKind,
      vmid: 101,
      createdAt: time == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true),
      sizeBytes: size,
      format: format,
    ),
    targetNode: targetNode,
    targetVmid: targetVmid,
    targetStorage: 'target',
    status: GuestRestorePlanStatus.preflightComplete,
    sourceArchiveVisible: true,
    sourceStorageUsable: true,
    targetNodeOnline: true,
    targetVmidAvailable: targetAvailable,
    targetStorageUsable: true,
    vmAllocateAvailable: targetVmidAllowed,
    datastoreAllocateSpaceAvailable: targetStorageAllowed,
    storageReadComplete: true,
    sourceVmBackup: sourcePermission,
    sourceDatastoreAllocateSpace: sourceStoragePermission,
    blockers: blockers,
  ),
);

QemuRestoreWireVerdict _validate({
  QemuRestoreFixtureObservation? reviewed,
  QemuRestoreFixtureObservation? reobserved,
  QemuRestoreFixtureScope? currentScope,
  String candidateNode = 'lab',
  List<QemuRestoreFixtureField> fields = _fields,
}) {
  final scope =
      reviewed?.scope ?? reobserved?.scope ?? QemuRestoreFixtureScope();
  return validateQemuRestoreFixtureIntent(
    currentScope: currentScope ?? scope,
    reviewed: reviewed ?? _observation(scope),
    reobserved: reobserved ?? _observation(scope, sequence: 2),
    candidateNode: candidateNode,
    fields: fields,
  );
}

void main() {
  test('recognizes one exact inert QEMU 9.2 source-sample shape', () {
    expect(_validate(), QemuRestoreWireVerdict.matchesSourceSample);
    expect(
      _validate(fields: _fields.reversed.toList()),
      QemuRestoreWireVerdict.matchesSourceSample,
    );
  });

  test(
    'rejects every unreviewed field, including false flags and duplicates',
    () {
      for (final field in [
        (name: 'force', value: false),
        (name: 'start', value: false),
        (name: 'live-restore', value: false),
        (name: 'ha-managed', value: false),
        (name: 'unique', value: false),
        (name: 'pool', value: 'pool'),
        (name: 'onboot', value: false),
        (name: 'net0', value: 'fixture'),
        (name: 'ostemplate', value: _volume),
        (name: 'target', value: 'lab'),
        _fields.first,
      ]) {
        expect(
          _validate(fields: [..._fields.take(2), field]),
          QemuRestoreWireVerdict.fieldMismatch,
        );
        expect(
          _validate(fields: [..._fields, field]),
          QemuRestoreWireVerdict.fieldMismatch,
        );
      }
      expect(
        _validate(fields: _fields.take(2).toList()),
        QemuRestoreWireVerdict.fieldMismatch,
      );
    },
  );

  test('binds would-be typed fields to the exact source and target', () {
    for (final fields in <List<QemuRestoreFixtureField>>[
      [(name: 'vmid', value: '901'), ..._fields.skip(1)],
      [(name: 'vmid', value: 901.0), ..._fields.skip(1)],
      [(name: 'vmid', value: 101), ..._fields.skip(1)],
      [(name: 'vmid', value: 902), ..._fields.skip(1)],
      [_fields[0], (name: 'archive', value: '-'), _fields[2]],
      [
        _fields[0],
        (name: 'archive', value: '/private/sample.vma.zst'),
        _fields[2],
      ],
      [
        _fields[0],
        (name: 'archive', value: 'archive:backup/other.vma.zst'),
        _fields[2],
      ],
      [_fields[0], _fields[1], (name: 'storage', value: 'target ')],
      [_fields[0], _fields[1], (name: 'storage', value: 'different')],
    ]) {
      expect(_validate(fields: fields), QemuRestoreWireVerdict.fieldMismatch);
    }
    for (final node in [' lab', 'Lab', 'localhost', 'another-node']) {
      expect(
        _validate(candidateNode: node),
        QemuRestoreWireVerdict.fieldMismatch,
      );
    }
  });

  test(
    'requires the exact five-package source sample in both observations',
    () {
      final scope = QemuRestoreFixtureScope();
      for (final sample in <QemuRestoreSourceSample?>[
        null,
        (
          manager: '9.2',
          qemuServer: '',
          storage: '',
          common: '',
          guestCommon: '',
        ),
        (
          manager: '9.2.1',
          qemuServer: '9.1.15',
          storage: '9.1.5',
          common: '9.1.12',
          guestCommon: '6.0.3',
        ),
        (
          manager: '9.2.0',
          qemuServer: '9.1.16',
          storage: '9.1.5',
          common: '9.1.12',
          guestCommon: '6.0.3',
        ),
        (
          manager: '9.2.0',
          qemuServer: '9.1.15',
          storage: '9.1.5-1',
          common: '9.1.12',
          guestCommon: '6.0.3',
        ),
        (
          manager: '9.2.0',
          qemuServer: '9.1.15',
          storage: '9.1.5',
          common: '9.1.11',
          guestCommon: '6.0.3',
        ),
        (
          manager: '9.2.0',
          qemuServer: '9.1.15',
          storage: '9.1.5',
          common: '9.1.12',
          guestCommon: '6.0.4',
        ),
      ]) {
        expect(
          _validate(reviewed: _observation(scope, sample: sample)),
          QemuRestoreWireVerdict.unsupportedSourceSample,
        );
        expect(
          _validate(
            reobserved: _observation(scope, sequence: 2, sample: sample),
          ),
          QemuRestoreWireVerdict.unsupportedSourceSample,
        );
      }
    },
  );

  test('requires newer distinct evidence in the same opaque fixture scope', () {
    final scope = QemuRestoreFixtureScope();
    final review = _observation(scope);
    for (final old in [
      _observation(QemuRestoreFixtureScope(), sequence: 2),
      _observation(scope, sequence: 1),
      _observation(scope, sequence: 0),
      (
        scope: scope,
        sequence: 2,
        sample: review.sample,
        preflight: review.preflight,
        sourceStorage: review.sourceStorage,
        targetStorage: review.targetStorage,
      ),
    ]) {
      expect(
        _validate(reviewed: review, reobserved: old),
        QemuRestoreWireVerdict.observationMismatch,
      );
    }
    expect(
      _validate(
        currentScope: QemuRestoreFixtureScope(),
        reviewed: review,
        reobserved: _observation(scope, sequence: 2),
      ),
      QemuRestoreWireVerdict.observationMismatch,
    );
    expect(
      _validate(reviewed: _observation(scope, sequence: -1)),
      QemuRestoreWireVerdict.observationMismatch,
    );
  });

  test(
    'changed archive identity or destination cannot borrow another preflight',
    () {
      final scope = QemuRestoreFixtureScope();
      for (final changed in [
        _observation(scope, sequence: 2, size: 8193),
        _observation(scope, sequence: 2, time: 1767225601),
        _observation(scope, sequence: 2, format: null),
        _observation(scope, sequence: 2, targetVmid: 902),
        _observation(
          scope,
          sequence: 2,
          sourceNode: 'another-node',
          targetNode: 'another-node',
        ),
        _observation(
          scope,
          sequence: 2,
          volume: 'archive:backup/vzdump-qemu-101-2026_01_02-00_00_00.vma.zst',
        ),
      ]) {
        expect(
          _validate(reviewed: _observation(scope), reobserved: changed),
          QemuRestoreWireVerdict.observationMismatch,
        );
      }
    },
  );

  test('blocks contradictory, unauthorized or unreviewed read-only plans', () {
    final scope = QemuRestoreFixtureScope();
    for (final invalid in [
      _observation(scope, sourceNode: 'other'),
      _observation(scope, sourceNode: 'localhost', targetNode: 'localhost'),
      _observation(scope, sourceKind: 'lxc'),
      _observation(scope, format: 'tar'),
      _observation(scope, targetVmid: 101),
      _observation(scope, targetVmid: 99),
      _observation(scope, size: null),
      _observation(scope, size: 0),
      _observation(scope, time: null),
      _observation(scope, time: 0),
      _observation(scope, volume: '-'),
      _observation(scope, volume: 'archive:backup/../archive.vma.zst'),
      _observation(
        scope,
        volume: 'archive:backup/vzdump-qemu-102-2026_01_01-00_00_00.vma.zst',
      ),
      _observation(
        scope,
        volume: 'archive:backup/vzdump-qemu-101-2026_01_01-00_00_00.vma',
      ),
      _observation(scope, sourceBackend: 'pbs'),
      _observation(scope, sourceBackend: 'nfs'),
      _observation(scope, targetBackend: 'lvmthin'),
      _observation(scope, sourceStorageActive: false),
      _observation(scope, targetSupportsImages: false),
      _observation(scope, targetAvailable: false),
      _observation(scope, targetVmidAllowed: false),
      _observation(scope, targetStorageAllowed: false),
      _observation(scope, sourcePermission: RestoreSourceGrant.denied),
      _observation(
        scope,
        sourceStoragePermission: RestoreSourceGrant.unavailable,
      ),
      _observation(scope, blockers: ['fixture blocker']),
    ]) {
      expect(
        _validate(reviewed: invalid),
        QemuRestoreWireVerdict.unusablePreflight,
      );
    }
  });
}
