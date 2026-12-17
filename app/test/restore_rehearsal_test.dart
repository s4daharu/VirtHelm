import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';

import 'support/restore_rehearsal.dart';

final _created = DateTime.utc(2026, 1, 1);

GuestRestorePlanPreflight _plan({
  String kind = 'qemu',
  DateTime? created,
  int target = 901,
  String storage = 'target',
  String source = 'archive',
  bool clean = true,
}) => GuestRestorePlanPreflight(
  sourceArchive: GuestBackupArchive(
    node: 'lab',
    storage: source,
    volid: '$source:backup/fixture-$kind-101',
    kind: kind,
    vmid: 101,
    createdAt: created ?? _created,
    sizeBytes: 100,
  ),
  targetNode: 'lab',
  targetVmid: target,
  targetStorage: storage,
  status: GuestRestorePlanStatus.preflightComplete,
  sourceArchiveVisible: true,
  sourceStorageUsable: true,
  targetNodeOnline: true,
  targetVmidAvailable: clean,
  targetStorageUsable: true,
  vmAllocateAvailable: true,
  datastoreAllocateSpaceAvailable: true,
  storageReadComplete: true,
);

RestoreRehearsal _ready({String kind = 'qemu'}) {
  final plan = _plan(kind: kind);
  final run = RestoreRehearsal(plan, reviewObservation: 4);
  expect(run.confirm('901', refreshed: plan, observation: 5), isTrue);
  return run;
}

RestoreFixtureReceipt _receipt({
  int id = 1,
  String kind = 'qemu',
  String node = 'lab',
  int target = 901,
}) => (id: id, kind: kind, node: node, vmid: target);

Guest _guest({
  String kind = 'qemu',
  String node = 'lab',
  bool running = false,
  bool template = false,
}) => Guest(
  node: node,
  vmid: 901,
  kind: kind,
  name: 'Fixture target',
  status: running ? 'running' : 'stopped',
  isTemplate: template,
);

void main() {
  test('a fresh exact review and typed alternate VMID are both required', () {
    final review = _plan();
    final run = RestoreRehearsal(review, reviewObservation: 4);
    expect(run.confirm('0901', refreshed: review, observation: 5), isFalse);
    expect(run.confirm('901', refreshed: review, observation: 4), isFalse);
    expect(
      run.confirm('901', refreshed: _plan(clean: false), observation: 6),
      isFalse,
    );
    expect(
      run.confirm('901', refreshed: _plan(storage: 'other'), observation: 7),
      isFalse,
    );
    expect(
      run.confirm(
        '901',
        refreshed: _plan(created: _created.add(const Duration(seconds: 1))),
        observation: 8,
      ),
      isFalse,
    );
    expect(
      run.confirm('901', refreshed: _plan(kind: 'lxc'), observation: 9),
      isFalse,
    );
    expect(
      run.confirm('901', refreshed: _plan(source: 'other'), observation: 10),
      isFalse,
    );
    expect(run.submit(observation: 10), isFalse);
    expect(run.intentCount, 0);
    expect(run.confirm('901', refreshed: review, observation: 11), isTrue);
  });

  test('a preflight cannot rehearse restoring over its own source VMID', () {
    final plan = _plan(target: 101);
    final run = RestoreRehearsal(plan, reviewObservation: 4);
    expect(run.confirm('101', refreshed: plan, observation: 5), isFalse);
  });

  for (final kind in ['qemu', 'lxc']) {
    test('$kind models one attempt and independent post-task evidence', () {
      final run = _ready(kind: kind);
      final receipt = _receipt(kind: kind);
      expect(run.submit(observation: 5), isTrue);
      expect(run.submit(observation: 5), isFalse);
      run.acceptReceipt(receipt);
      run.observeTask(receipt, RestoreFixtureTask.running, observation: 6);
      expect(run.state, RestoreRehearsalState.tracking);
      run.observeTask(receipt, RestoreFixtureTask.succeeded, observation: 7);
      expect(run.state, RestoreRehearsalState.taskSucceeded);
      run.observeInventory(
        [_guest(kind: kind)],
        complete: true,
        observation: 7,
      );
      run.observeInventory(
        [_guest(kind: kind)],
        complete: false,
        observation: 8,
      );
      run.observeInventory(
        [_guest(kind: kind, running: true)],
        complete: true,
        observation: 9,
      );
      run.observeInventory(
        [_guest(kind: kind), _guest(kind: kind, node: 'other')],
        complete: true,
        observation: 10,
      );
      expect(run.state, RestoreRehearsalState.taskSucceeded);
      run.observeInventory(
        [_guest(kind: kind)],
        complete: true,
        observation: 9,
      );
      expect(run.state, RestoreRehearsalState.taskSucceeded);
      run.observeInventory(
        [_guest(kind: kind)],
        complete: true,
        observation: 11,
      );
      expect(run.state, RestoreRehearsalState.targetObserved);
      expect(run.intentCount, 1);
    });
  }

  for (final entry in {
    'another node': _guest(node: 'other'),
    'another guest kind': _guest(kind: 'lxc'),
    'a template': _guest(template: true),
  }.entries) {
    test('a single matching VMID is not enough: ${entry.key}', () {
      final run = _ready();
      expect(run.submit(observation: 5), isTrue);
      run.acceptReceipt(_receipt());
      run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 6);

      run.observeInventory([entry.value], complete: true, observation: 7);
      expect(run.state, RestoreRehearsalState.taskSucceeded);
      expect(run.submit(observation: 7), isFalse);

      run.observeInventory([_guest()], complete: true, observation: 8);
      expect(run.state, RestoreRehearsalState.targetObserved);
      expect(run.intentCount, 1);
    });
  }

  test(
    'a negative initial observation cannot be promoted by a fresh check',
    () {
      final plan = _plan();
      final invalid = RestoreRehearsal(plan, reviewObservation: -1);
      expect(invalid.confirm('901', refreshed: plan, observation: 1), isFalse);
      expect(invalid.submit(observation: 1), isFalse);
      expect(invalid.intentCount, 0);

      final fresh = RestoreRehearsal(plan, reviewObservation: 0);
      expect(fresh.confirm('901', refreshed: plan, observation: 1), isTrue);
    },
  );

  test('scope expiry while tracking rejects late success and replay', () {
    final run = _ready();
    expect(run.submit(observation: 5), isTrue);
    run.acceptReceipt(_receipt());
    run.observeTask(_receipt(), RestoreFixtureTask.running, observation: 6);
    expect(run.state, RestoreRehearsalState.tracking);

    run.expire();
    expect(run.state, RestoreRehearsalState.unknown);
    run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 7);
    run.observeInventory([_guest()], complete: true, observation: 8);
    expect(run.state, RestoreRehearsalState.unknown);
    expect(run.confirm('901', refreshed: _plan(), observation: 9), isFalse);
    expect(run.submit(observation: 9), isFalse);
    expect(run.intentCount, 1);
  });

  test('missing or wrong receipts hold uncertainty and never replay', () {
    for (final reply in [
      null,
      _receipt(id: 0),
      _receipt(node: 'other'),
      _receipt(kind: 'lxc'),
      _receipt(target: 902),
    ]) {
      final run = _ready();
      expect(run.submit(observation: 5), isTrue);
      run.acceptReceipt(reply);
      expect(run.state, RestoreRehearsalState.unknown);
      run.acceptReceipt(_receipt());
      run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 7);
      run.observeInventory([_guest()], complete: true, observation: 8);
      expect(run.state, RestoreRehearsalState.unknown);
      expect(run.submit(observation: 5), isFalse);
      expect(run.intentCount, 1);
    }
  });

  test(
    'mismatched task identity and ambiguous replies do not report success',
    () {
      for (final item in [
        (_receipt(id: 2), RestoreFixtureTask.succeeded),
        (_receipt(), RestoreFixtureTask.unknown),
      ]) {
        final run = _ready();
        expect(run.submit(observation: 5), isTrue);
        run.acceptReceipt(_receipt());
        run.observeTask(item.$1, item.$2, observation: 6);
        expect(run.state, RestoreRehearsalState.unknown);
        expect(run.submit(observation: 5), isFalse);
      }
    },
  );

  test('out-of-order task evidence cannot override a newer observation', () {
    final run = _ready();
    run.submit(observation: 5);
    run.acceptReceipt(_receipt());
    run.observeTask(_receipt(), RestoreFixtureTask.running, observation: 8);
    run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 7);
    expect(run.state, RestoreRehearsalState.tracking);
  });

  test('a failed task does not claim cleanup or allow another attempt', () {
    final run = _ready();
    run.submit(observation: 5);
    run.acceptReceipt(_receipt());
    run.observeTask(_receipt(), RestoreFixtureTask.failed, observation: 6);
    run.observeInventory([], complete: true, observation: 7);
    expect(run.state, RestoreRehearsalState.taskFailed);
    expect(run.submit(observation: 5), isFalse);
  });

  test('scope expiry blocks future steps but keeps known task outcome', () {
    final drift = _ready();
    expect(drift.submit(observation: 6), isFalse);
    expect(drift.submit(observation: 5), isFalse);
    expect(drift.intentCount, 0);
    final ready = _ready()..expire();
    expect(ready.submit(observation: 5), isFalse);
    expect(ready.intentCount, 0);
    final inflight = _ready()..submit(observation: 5);
    inflight.expire();
    inflight.acceptReceipt(_receipt());
    expect(inflight.state, RestoreRehearsalState.unknown);
    final finished = _ready()..submit(observation: 5);
    finished.acceptReceipt(_receipt());
    finished.observeTask(
      _receipt(),
      RestoreFixtureTask.succeeded,
      observation: 6,
    );
    finished.expire();
    finished.observeInventory([_guest()], complete: true, observation: 7);
    expect(finished.state, RestoreRehearsalState.taskSucceeded);
  });
}
