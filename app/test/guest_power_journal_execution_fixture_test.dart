import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_power_execution_fixture.dart';
import 'package:virthelm/core/guest_power_outcomes.dart';
import 'package:virthelm/core/guest_power_recovery_journal.dart';
import 'package:virthelm/core/models.dart';

const _action = GuestAction.shutdown;
const _checked = GuestPowerReviewFinding.checkedMatch;
const _status = ServerTaskStatus(status: 'stopped', exitStatus: 'OK');
const _vm = Guest(
  node: 'test-node',
  vmid: 101,
  kind: 'qemu',
  name: 'Test VM',
  status: 'running',
);
const _ct = Guest(
  node: 'test-node',
  vmid: 102,
  kind: 'lxc',
  name: 'Test CT',
  status: 'running',
);
const _binding = (
  profileId: 'fixture-profile',
  configurationId: 'fixture-config',
);
final _key = List<int>.generate(32, (i) => i + 10);
final _time = DateTime.utc(2026, 12, 17, 12);

PowerBatchFixtureScope _scope({int generation = 1, String? config}) => (
  session: (profileId: _binding.profileId, generation: generation),
  configurationId: config ?? _binding.configurationId,
  route: Object(),
  foregroundEpoch: 2,
  networkEpoch: 3,
  authorizationEpoch: 4,
  observation: 5,
);

String _receipt(Guest guest) =>
    'UPID:${guest.node}:00000001:00000002:68E77800:'
    '${guest.kind == 'qemu' ? 'qm' : 'vz'}shutdown:${guest.vmid}:fixture@pve:';

Inventory _inventory(Guest guest, {bool stopped = false}) => Inventory(
  nodes: const [Node(name: 'test-node', status: 'online')],
  guests: [
    Guest(
      node: guest.node,
      vmid: guest.vmid,
      kind: guest.kind,
      name: guest.name,
      status: stopped ? 'stopped' : 'running',
    ),
  ],
  fetchedAt: _time,
);

PowerBatchFixtureScript _reply(Guest guest) => PowerBatchFixtureScript(
  finding: _checked,
  recheck: _inventory(guest),
  receipt: _receipt(guest),
  statuses: const [_status],
  reconcile: _inventory(guest, stopped: true),
);

PowerRecoveryDiskFiles _files() {
  final files = PowerRecoveryDiskFiles.createTemporary();
  addTearDown(files.dispose);
  return files;
}

PowerRecoveryJournal _journal(
  PowerRecoveryStore store, {
  DateTime Function()? clock,
}) => PowerRecoveryJournal(store, _key, clock: clock ?? () => _time);

PowerBatchExecutionFixture _fixture(
  PowerBatchFixtureGateway gateway,
  List<Guest> guests, {
  PowerBatchFixtureScope? scope,
  PowerBatchFixtureScope? Function()? current,
  DateTime Function()? clock,
}) {
  final active = scope ?? _scope();
  return PowerBatchExecutionFixture(
    scope: active,
    currentScope: current ?? () => active,
    action: _action,
    review: {for (final guest in guests) guest: _checked},
    gateway: gateway,
    clock: clock ?? () => _time,
  );
}

Future<bool> _run(PowerBatchExecutionFixture fixture, List<Guest> guests) =>
    fixture.run(fixture.confirm(_action, guests)!);

String _events(PowerBatchFixtureGateway gateway) => gateway.events
    .map((event) => '${event.kind.name}:${event.guest.vmid}')
    .join(' ');

void main() {
  test(
    'the same hold blocks a second fake gateway and survives a generation or configuration change',
    () async {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final journal = _journal(files.open(anchor))..initialize();
      final pending = Completer<String?>();
      final firstGateway = PowerBatchFixtureGateway({
        _vm: PowerBatchFixtureScript(
          finding: _checked,
          recheck: _inventory(_vm),
          receipt: pending.future,
        ),
      }, journal: journal);
      final first = _fixture(firstGateway, [_vm]);
      final action = _run(first, [_vm]);
      await Future<void>.delayed(Duration.zero);
      expect(_events(firstGateway), 'recheck:101 submit:101');
      expect(anchor.revision, 1);
      expect(journal.condition(_binding, 101), PowerHoldState.blocked);

      final competing = PowerBatchFixtureGateway({
        _vm: _reply(_vm),
      }, journal: journal);
      final peer = _fixture(competing, [_vm]);
      expect(await _run(peer, [_vm]), isTrue);
      expect(competing.events, isEmpty);

      pending.complete(null);
      expect(await action, isTrue);
      expect(first.stage(_vm), PowerBatchStage.unknown);
      final restartedStore = files.open(anchor);
      final restarted = _journal(restartedStore);
      final nextGateway = PowerBatchFixtureGateway({
        _vm: _reply(_vm),
        _ct: _reply(_ct),
      }, journal: restarted);
      final next = _fixture(nextGateway, [
        _vm,
        _ct,
      ], scope: _scope(generation: 2, config: 'replacement-config'));
      expect(await _run(next, [_vm, _ct]), isTrue);
      expect(next.preflight(_vm), GuestPowerReviewFinding.unresolvedOperation);
      expect(next.stage(_ct), PowerBatchStage.succeeded);
      expect(
        _events(nextGateway),
        'recheck:102 submit:102 status:102 reconcile:102',
      );
      expect(restarted.condition(_binding, 101), PowerHoldState.blocked);
      expect(restarted.condition(_binding, 102), PowerHoldState.clear);
    },
  );

  test(
    'all unacknowledged reservation cuts fence the synthetic submit event',
    () async {
      for (final (cut, expected) in [
        (PowerRecoveryCut.beforeAnchor, PowerHoldState.clear),
        (PowerRecoveryCut.beforeRename, PowerHoldState.unavailable),
        (PowerRecoveryCut.afterRename, PowerHoldState.blocked),
      ]) {
        final files = _files();
        final anchor = PowerRecoveryAnchor();
        expect(_journal(files.open(anchor)).initialize(), isTrue);
        final cutJournal = _journal(files.open(anchor, cut: cut));
        final gateway = PowerBatchFixtureGateway({
          _vm: _reply(_vm),
        }, journal: cutJournal);
        final fixture = _fixture(gateway, [_vm]);
        expect(await _run(fixture, [_vm]), isTrue);
        expect(_events(gateway), 'recheck:101', reason: cut.name);
        expect(fixture.taskOutcome(_vm), isNull);
        expect(
          _journal(files.open(anchor)).condition(_binding, 101),
          expected,
          reason: cut.name,
        );
      }
    },
  );

  test(
    'a missing journal stops a reviewed batch before its first recheck',
    () async {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final journal = _journal(files.open(anchor));
      final gateway = PowerBatchFixtureGateway({
        _vm: _reply(_vm),
      }, journal: journal);
      final fixture = _fixture(gateway, [_vm]);
      expect(await _run(fixture, [_vm]), isTrue);
      expect(gateway.events, isEmpty);
      expect(fixture.preflight(_vm), GuestPowerReviewFinding.readUnavailable);
    },
  );

  test(
    'an uncommitted exact receipt does not start polling or support restart clearance',
    () async {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final journal = _journal(files.open(anchor))..initialize();
      final pending = Completer<String?>();
      final gateway = PowerBatchFixtureGateway({
        _vm: PowerBatchFixtureScript(
          finding: _checked,
          recheck: _inventory(_vm),
          receipt: pending.future,
          statuses: const [_status],
          reconcile: _inventory(_vm, stopped: true),
        ),
      }, journal: journal);
      final fixture = _fixture(gateway, [_vm]);
      final run = _run(fixture, [_vm]);
      await Future<void>.delayed(Duration.zero);
      expect(_events(gateway), 'recheck:101 submit:101');
      anchor.writesEnabled = false;
      pending.complete(_receipt(_vm));
      expect(await run, isTrue);
      expect(_events(gateway), 'recheck:101 submit:101');
      expect(fixture.taskOutcome(_vm), OperationOutcome.unknown);
      expect(anchor.revision, 1);

      anchor.writesEnabled = true;
      final restarted = _journal(files.open(anchor));
      expect(restarted.condition(_binding, 101), PowerHoldState.blocked);
      expect(
        restarted.beginReconciliation(
          _binding,
          _vm,
          _action,
          receipt: _receipt(_vm),
          status: _status,
        ),
        isNull,
      );
    },
  );

  test(
    'failed journal clear preserves separate task evidence for explicit read-only recovery',
    () async {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final journal = _journal(files.open(anchor))..initialize();
      final pending = Completer<Inventory?>();
      final gateway = PowerBatchFixtureGateway({
        _vm: PowerBatchFixtureScript(
          finding: _checked,
          recheck: _inventory(_vm),
          receipt: _receipt(_vm),
          statuses: const [_status],
          reconcile: pending.future,
        ),
      }, journal: journal);
      final fixture = _fixture(gateway, [_vm]);
      final run = _run(fixture, [_vm]);
      await Future<void>.delayed(Duration.zero);
      expect(
        _events(gateway),
        'recheck:101 submit:101 status:101 reconcile:101',
      );
      expect(anchor.revision, 2);
      anchor.writesEnabled = false;
      pending.complete(_inventory(_vm, stopped: true));
      expect(await run, isTrue);
      expect(fixture.stage(_vm), PowerBatchStage.unknown);
      expect(fixture.taskOutcome(_vm), OperationOutcome.succeeded);
      expect(anchor.revision, 2);

      anchor.writesEnabled = true;
      final restarted = _journal(files.open(anchor));
      expect(restarted.condition(_binding, 101), PowerHoldState.blocked);
      final recovered = restarted.beginReconciliation(
        _binding,
        _vm,
        _action,
        receipt: _receipt(_vm),
        status: _status,
      )!;
      expect(
        restarted.finishReconciliation(
          recovered,
          _binding,
          _inventory(_vm, stopped: true),
        ),
        isTrue,
      );
      expect(anchor.revision, 3);
      expect(restarted.condition(_binding, 101), PowerHoldState.clear);
      expect(
        _events(gateway),
        'recheck:101 submit:101 status:101 reconcile:101',
      );
    },
  );

  test(
    'synchronous scope cancellation stops before even a synthetic recheck',
    () async {
      for (final fromClock in [false, true]) {
        final files = _files();
        final anchor = PowerRecoveryAnchor();
        final journal = _journal(files.open(anchor))..initialize();
        final snapshot = _scope();
        final gateway = PowerBatchFixtureGateway({
          _vm: _reply(_vm),
        }, journal: journal);
        var armed = false;
        late final PowerBatchExecutionFixture fixture;
        fixture = _fixture(
          gateway,
          [_vm],
          scope: snapshot,
          current: () {
            if (armed && !fromClock) fixture.cancel();
            return snapshot;
          },
          clock: () {
            if (armed && fromClock) fixture.cancel();
            return _time;
          },
        );
        final approval = fixture.confirm(_action, [_vm])!;
        armed = true;
        await fixture.run(approval);
        expect(gateway.events, isEmpty, reason: 'fromClock=$fromClock');
        expect(anchor.revision, 0);
        expect(journal.condition(_binding, 101), PowerHoldState.clear);
      }
    },
  );

  test(
    'same-route callbacks cannot dispatch from a replaced or unreadable journal',
    () async {
      for (final (boundary, removeImage, expected, revision) in [
        ('preflight', false, '', 0),
        ('submit', false, 'recheck:101', 1),
        ('submit', true, 'recheck:101', 1),
        ('poll', false, 'recheck:101 submit:101', 2),
        ('reconcile', false, 'recheck:101 submit:101 status:101', 2),
      ]) {
        final files = _files();
        final anchor = PowerRecoveryAnchor();
        final snapshot = _scope();
        var sawPreflightClock = false;
        var sawTicket = false;
        var replaced = false;
        final journal = _journal(
          files.open(anchor),
          clock: () {
            sawTicket = true;
            return _time;
          },
        )..initialize();
        final gateway = PowerBatchFixtureGateway({
          _vm: _reply(_vm),
        }, journal: journal);
        final fixture = _fixture(
          gateway,
          [_vm],
          scope: snapshot,
          clock: () {
            sawPreflightClock = true;
            return _time;
          },
          current: () {
            if (!replaced &&
                switch (boundary) {
                  'preflight' => sawPreflightClock,
                  'submit' => anchor.revision == 1,
                  'poll' => anchor.revision == 2,
                  _ => sawTicket,
                }) {
              replaced = true;
              if (removeImage) {
                files.replacePublishedForFixture(null);
              } else {
                _journal(files.open(anchor));
              }
            }
            return snapshot;
          },
        );
        expect(await _run(fixture, [_vm]), isTrue);
        expect(replaced, isTrue);
        expect(
          _events(gateway),
          expected,
          reason: '$boundary removeImage=$removeImage',
        );
        expect(anchor.revision, revision);
        final restarted = _journal(files.open(anchor));
        expect(
          restarted.condition(_binding, 101),
          removeImage
              ? PowerHoldState.unavailable
              : boundary == 'preflight'
              ? PowerHoldState.clear
              : PowerHoldState.blocked,
        );
      }
    },
  );

  test(
    'a route revocation during journal evidence validation keeps the hold and stops later guests',
    () async {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final snapshot = _scope();
      PowerBatchFixtureScope? active = snapshot;
      var revokeOnNextClock = false;
      final journal = _journal(
        files.open(anchor),
        clock: () {
          if (revokeOnNextClock) {
            revokeOnNextClock = false;
            active = null;
          }
          return _time;
        },
      )..initialize();
      final pending = Completer<Inventory?>();
      final gateway = PowerBatchFixtureGateway({
        _vm: PowerBatchFixtureScript(
          finding: _checked,
          recheck: _inventory(_vm),
          receipt: _receipt(_vm),
          statuses: const [_status],
          reconcile: pending.future,
        ),
        _ct: _reply(_ct),
      }, journal: journal);
      final fixture = _fixture(
        gateway,
        [_vm, _ct],
        scope: snapshot,
        current: () => active,
      );
      final run = _run(fixture, [_vm, _ct]);
      await Future<void>.delayed(Duration.zero);
      expect(
        _events(gateway),
        'recheck:101 submit:101 status:101 reconcile:101',
      );
      revokeOnNextClock = true;
      pending.complete(_inventory(_vm, stopped: true));
      expect(await run, isTrue);
      expect(fixture.stage(_vm), PowerBatchStage.unknown);
      expect(fixture.taskOutcome(_vm), OperationOutcome.succeeded);
      expect(
        _events(gateway),
        'recheck:101 submit:101 status:101 reconcile:101',
      );
      expect(anchor.revision, 2);
      expect(journal.condition(_binding, 101), PowerHoldState.blocked);
    },
  );
}
