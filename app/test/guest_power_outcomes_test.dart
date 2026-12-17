import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_power_outcomes.dart';
import 'package:virthelm/core/models.dart';

const _session = (profileId: 'fixture', generation: 8);
const _reconnected = (profileId: 'fixture', generation: 9);
const _other = (profileId: 'other', generation: 8);
const _vm = Guest(
  node: 'pve',
  kind: 'qemu',
  vmid: 101,
  name: 'VM',
  status: 'running',
);
const _ct = Guest(
  node: 'pve',
  kind: 'lxc',
  vmid: 102,
  name: 'CT',
  status: 'running',
);
const _vmUpid =
    'UPID:pve:00000001:00000002:68E77800:qmshutdown:101:reader@pve:';
const _ctUpid =
    'UPID:pve:00000003:00000004:68E77800:vzshutdown:102:reader@pve:';
const _vmTask = (node: 'pve', upid: _vmUpid);
const _ctTask = (node: 'pve', upid: _ctUpid);
const _ok = ServerTaskStatus(status: 'stopped', exitStatus: 'OK');
final _now = DateTime.utc(2026, 12, 1, 12);

Guest _stopped(
  Guest guest, {
  String? node,
  String? kind,
  bool template = false,
}) => Guest(
  node: node ?? guest.node,
  kind: kind ?? guest.kind,
  vmid: guest.vmid,
  name: guest.name,
  status: 'stopped',
  isTemplate: template,
);

Inventory _inventory(
  List<Guest> guests, {
  DateTime? fetchedAt,
  int malformed = 0,
}) => Inventory(
  nodes: const [Node(name: 'pve', status: 'online')],
  guests: guests,
  fetchedAt: fetchedAt ?? _now,
  malformedGuestRecords: malformed,
);

PowerBatchOutcomes _batch() => PowerBatchOutcomes(
  session: _session,
  action: GuestAction.shutdown,
  review: const {
    _vm: GuestPowerReviewFinding.checkedMatch,
    _ct: GuestPowerReviewFinding.checkedMatch,
  },
  clock: () => _now,
);

void main() {
  test(
    'one post-terminal inventory read reconciles only the guests complete at its start',
    () {
      final batch = _batch()
        ..recordReceipt(_session, _vm, _vmUpid)
        ..recordReceipt(_session, _ct, _ctUpid)
        ..recordStatus(
          _session,
          _ct,
          _ctTask,
          const ServerTaskStatus(status: 'running'),
        )
        ..recordStatus(_session, _vm, _vmTask, _ok);
      expect(batch.stage(_vm), PowerBatchStage.awaitingInventory);
      expect(batch.stage(_ct), PowerBatchStage.running);
      final read = batch.beginInventoryRead(_session)!;
      batch.recordStatus(
        _session,
        _ct,
        _ctTask,
        const ServerTaskStatus(status: 'stopped', exitStatus: 'ERROR'),
      );
      batch.finishInventoryRead(
        _session,
        read,
        _inventory([_stopped(_vm), _ct]),
      );
      expect(batch.stage(_vm), PowerBatchStage.succeeded);
      expect(batch.stage(_ct), PowerBatchStage.awaitingInventory);
      final postFailure = batch.beginInventoryRead(_session)!;
      batch.finishInventoryRead(
        _session,
        postFailure,
        _inventory([_stopped(_vm), _ct]),
      );
      expect(batch.stage(_ct), PowerBatchStage.failed);
      expect(batch.stage(_vm), PowerBatchStage.succeeded);
      expect(batch.beginInventoryRead(_session), isNull);
    },
  );

  test(
    'a reported state match alone cannot acquire a task, nor can unknown or blocked targets',
    () {
      final batch =
          PowerBatchOutcomes(
              session: _session,
              action: GuestAction.shutdown,
              review: const {
                _vm: GuestPowerReviewFinding.reportedMatch,
                _ct: GuestPowerReviewFinding.readDenied,
              },
            )
            ..recordReceipt(_session, _vm, _vmUpid)
            ..recordReceipt(_session, _ct, _ctUpid);
      expect(batch.stage(_vm), PowerBatchStage.excluded);
      expect(batch.stage(_ct), PowerBatchStage.excluded);
      final wrongState = _stopped(_vm);
      final blocked = PowerBatchOutcomes(
        session: _session,
        action: GuestAction.shutdown,
        review: {wrongState: GuestPowerReviewFinding.checkedMatch},
      )..recordReceipt(_session, wrongState, _vmUpid);
      expect(blocked.stage(wrongState), PowerBatchStage.excluded);
      expect(
        () => PowerBatchOutcomes(
          session: _session,
          action: GuestAction.shutdown,
          review: {
            _vm: GuestPowerReviewFinding.checkedMatch,
            wrongState: GuestPowerReviewFinding.checkedMatch,
          },
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'even a claimed match cannot admit a placeholder or alias as a power node',
    () {
      for (final (node, expected) in [
        ('Unknown', PowerBatchStage.excluded),
        ('localhost', PowerBatchStage.excluded),
        ('LocalHost', PowerBatchStage.excluded),
        ('..', PowerBatchStage.excluded),
        ('pve/b', PowerBatchStage.excluded),
        ('node-', PowerBatchStage.excluded),
        ('9', PowerBatchStage.reviewed),
        ('PVE-2', PowerBatchStage.reviewed),
      ]) {
        final guest = _stopped(_vm, node: node);
        final batch = PowerBatchOutcomes(
          session: _session,
          action: GuestAction.start,
          review: {guest: GuestPowerReviewFinding.checkedMatch},
        );
        expect(batch.stage(guest), expected, reason: node);
      }
    },
  );

  test(
    'mismatched or ambiguous receipts stay unknown even after another receipt',
    () {
      for (final receipt in [
        null,
        '',
        'UPID:pve:',
        _ctUpid,
        _vmUpid.replaceFirst('pve:', 'other:'),
        _vmUpid.replaceFirst(':101:', ':102:'),
        _vmUpid.replaceFirst('qmshutdown', 'qmstop'),
        _vmUpid.replaceFirst('qmshutdown', 'vzshutdown'),
        _vmUpid.replaceFirst('reader@pve', 'bad actor'),
        _vmUpid.replaceFirst(':00000001:', ':1:'),
        _vmUpid.replaceFirst(':00000002:', ':0000000002:'),
      ]) {
        final batch = _batch()
          ..recordReceipt(_session, _vm, receipt)
          ..recordReceipt(_session, _vm, _vmUpid)
          ..recordStatus(_session, _vm, _vmTask, _ok)
          ..recordReceipt(_session, _ct, _ctUpid);
        expect(batch.stage(_vm), PowerBatchStage.unknown, reason: receipt);
        expect(batch.stage(_ct), PowerBatchStage.running);
        expect(batch.beginInventoryRead(_session), isNull);
      }
    },
  );

  test(
    'stale sessions, lookalike guests and a different task cannot complete a row',
    () {
      final batch = _batch()
        ..recordReceipt(_other, _vm, _vmUpid)
        ..recordReceipt(_session, _stopped(_vm), _vmUpid);
      expect(batch.stage(_vm), PowerBatchStage.reviewed);
      batch
        ..recordReceipt(_session, _vm, _vmUpid)
        ..recordStatus(_reconnected, _vm, _vmTask, _ok)
        ..recordStatus(_other, _vm, _vmTask, _ok);
      expect(batch.stage(_vm), PowerBatchStage.running);
      batch.recordStatus(_session, _vm, _ctTask, _ok);
      expect(batch.stage(_vm), PowerBatchStage.unknown);
      expect(batch.stage(_ct), PowerBatchStage.reviewed);
    },
  );

  test(
    'timeouts, conflicting and incomplete task results cannot become successful',
    () {
      for (final reply in const <ServerTaskStatus?>[
        null,
        ServerTaskStatus(status: 'unknown'),
        ServerTaskStatus(status: 'running', exitStatus: 'OK'),
        ServerTaskStatus(status: 'stopped'),
        ServerTaskStatus(status: 'stopped', exitStatus: 'unknown'),
        ServerTaskStatus(status: 'stopped', exitStatus: ' '),
      ]) {
        final batch = _batch()
          ..recordReceipt(_session, _vm, _vmUpid)
          ..recordStatus(_session, _vm, _vmTask, reply)
          ..recordStatus(_session, _vm, _vmTask, _ok);
        expect(batch.stage(_vm), PowerBatchStage.unknown);
        expect(batch.beginInventoryRead(_session), isNull);
      }
    },
  );

  test('only a clean later exact-target read can corroborate task success', () {
    for (final after in <Inventory?>[
      null,
      _inventory([]),
      _inventory([_vm]),
      _inventory([_stopped(_vm, node: 'other')]),
      _inventory([_stopped(_vm, kind: 'lxc')]),
      _inventory([_stopped(_vm, template: true)]),
      _inventory([_stopped(_vm), _stopped(_vm)]),
      _inventory([_stopped(_vm)], malformed: 1),
      _inventory([
        _stopped(_vm),
      ], fetchedAt: _now.subtract(const Duration(seconds: 1))),
    ]) {
      final batch = _batch()
        ..recordReceipt(_session, _vm, _vmUpid)
        ..recordStatus(_session, _vm, _vmTask, _ok);
      final read = batch.beginInventoryRead(_session)!;
      batch.finishInventoryRead(
        _reconnected,
        read,
        _inventory([_stopped(_vm)]),
      );
      expect(batch.stage(_vm), PowerBatchStage.awaitingInventory);
      batch.finishInventoryRead(_session, read, after);
      batch.finishInventoryRead(_session, read, _inventory([_stopped(_vm)]));
      expect(batch.stage(_vm), PowerBatchStage.unknown);
      expect(batch.taskOutcome(_vm), OperationOutcome.succeeded);
    }
  });
  test(
    'start, reboot and force stop each require the exact worker and final state',
    () {
      for (final (guest, action, worker, after) in [
        (_stopped(_vm), GuestAction.start, 'qmstart', _vm),
        (_stopped(_ct), GuestAction.start, 'vzstart', _ct),
        (_vm, GuestAction.reboot, 'qmreboot', _vm),
        (_ct, GuestAction.reboot, 'vzreboot', _ct),
        (_vm, GuestAction.stop, 'qmstop', _stopped(_vm)),
        (_ct, GuestAction.stop, 'vzstop', _stopped(_ct)),
      ]) {
        final task = (
          node: 'pve',
          upid:
              'UPID:pve:00000001:100000002:68E77800:$worker:${guest.vmid}:reader@pve!app:',
        );
        final batch =
            PowerBatchOutcomes(
                session: _session,
                action: action,
                review: {guest: GuestPowerReviewFinding.checkedMatch},
                clock: () => _now,
              )
              ..recordReceipt(_session, guest, task.upid)
              ..recordStatus(_session, guest, task, _ok);
        final read = batch.beginInventoryRead(_session)!;
        expect(batch.beginInventoryRead(_session), isNull);
        batch.finishInventoryRead(_session, read, _inventory([after]));
        expect(batch.stage(guest), PowerBatchStage.succeeded, reason: worker);
      }
    },
  );

  test(
    'late or foreign inventory cannot corroborate a completed operation',
    () {
      var time = _now;
      final batch =
          PowerBatchOutcomes(
              session: _session,
              action: GuestAction.shutdown,
              review: const {_vm: GuestPowerReviewFinding.checkedMatch},
              clock: () => time,
            )
            ..recordReceipt(_session, _vm, _vmUpid)
            ..recordStatus(_session, _vm, _vmTask, _ok);
      final peer = _batch()
        ..recordReceipt(_session, _vm, _vmUpid)
        ..recordStatus(_session, _vm, _vmTask, _ok);
      final read = batch.beginInventoryRead(_session)!;
      final other = peer.beginInventoryRead(_session)!;
      batch.finishInventoryRead(_session, other, _inventory([_stopped(_vm)]));
      expect(batch.stage(_vm), PowerBatchStage.awaitingInventory);
      time = _now.add(const Duration(minutes: 2));
      batch.finishInventoryRead(
        _session,
        read,
        _inventory([_stopped(_vm)], fetchedAt: time),
      );
      expect(batch.stage(_vm), PowerBatchStage.unknown);
    },
  );
}
