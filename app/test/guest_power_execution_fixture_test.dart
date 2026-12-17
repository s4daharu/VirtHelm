import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_power_execution_fixture.dart';
import 'package:virthelm/core/guest_power_outcomes.dart';
import 'package:virthelm/core/guest_power_recovery_journal.dart';
import 'package:virthelm/core/models.dart';

const _session = (profileId: 'fixture', generation: 8);
final _scope = (
  session: _session,
  configurationId: 'fixture-config',
  route: Object(),
  foregroundEpoch: 2,
  networkEpoch: 3,
  authorizationEpoch: 4,
  observation: 5,
);
final _time = DateTime.utc(2026, 12, 17);
const _action = GuestAction.shutdown;
const _checked = GuestPowerReviewFinding.checkedMatch;
const _running = ServerTaskStatus(status: 'running');
const _ok = ServerTaskStatus(status: 'stopped', exitStatus: 'OK');
const _failed = ServerTaskStatus(status: 'stopped', exitStatus: 'ERROR');

Guest _guest(
  int vmid, {
  String node = 'PVE-2',
  String? kind,
  bool stopped = false,
}) => Guest(
  node: node,
  kind: kind ?? (vmid.isEven ? 'lxc' : 'qemu'),
  vmid: vmid,
  name: 'test-$vmid',
  status: stopped ? 'stopped' : 'running',
);

Inventory _inventory(Guest guest, {DateTime? at, bool malformed = false}) =>
    Inventory(
      nodes: [Node(name: guest.node, status: 'online')],
      guests: [guest],
      fetchedAt: at ?? _time,
      malformedGuestRecords: malformed ? 1 : 0,
    );

String _receipt(Guest guest) =>
    'UPID:${guest.node}:00000001:00000002:68E77800:'
    '${guest.kind == 'qemu' ? 'qm' : 'vz'}shutdown:${guest.vmid}:fixture@pve:';

PowerBatchFixtureScript _script(
  Guest guest, {
  List<FutureOr<ServerTaskStatus?>> statuses = const [_ok],
  bool wrongReceipt = false,
  FutureOr<Inventory?>? recheck,
  Inventory? reconciled,
  GuestPowerReviewFinding finding = _checked,
}) => PowerBatchFixtureScript(
  recheck: recheck ?? _inventory(guest),
  finding: finding,
  receipt: wrongReceipt ? _receipt(_guest(999)) : _receipt(guest),
  statuses: statuses,
  reconcile: reconciled ?? _inventory(_guest(guest.vmid, stopped: true)),
);

PowerBatchFixtureGateway _gateway(Map<Guest, PowerBatchFixtureScript> script) {
  final journal = PowerRecoveryJournal(
    PowerRecoveryStore.fresh(),
    List<int>.filled(32, 7),
    clock: () => _time,
  )..initialize();
  return PowerBatchFixtureGateway(script, journal: journal);
}

PowerBatchExecutionFixture _fixture(
  Map<Guest, GuestPowerReviewFinding> review,
  PowerBatchFixtureGateway gateway, {
  PowerBatchFixtureScope? Function()? current,
}) => PowerBatchExecutionFixture(
  scope: _scope,
  currentScope: current ?? () => _scope,
  action: _action,
  review: review,
  gateway: gateway,
  clock: () => _time,
);

String _events(PowerBatchFixtureGateway gateway) => gateway.events
    .map((event) => '${event.kind.name}:${event.guest.vmid}')
    .join(' ');

void main() {
  test(
    'confirmation snapshots exact guests and action without silently shrinking it',
    () async {
      final guest = _guest(101);
      final blocked = _guest(102);
      final fake = _gateway({guest: _script(guest)});
      final review = {
        guest: _checked,
        blocked: GuestPowerReviewFinding.reportedMatch,
      };
      final fixture = _fixture(review, fake);
      review.clear();
      expect(fixture.confirm(GuestAction.stop, [guest]), isNull);
      expect(fixture.confirm(_action, [guest, blocked]), isNull);
      expect(fixture.confirm(_action, [_guest(101)]), isNull);
      expect(fixture.confirm(_action, [guest, guest]), isNull);
      expect(fixture.confirm(_action, []), isNull);
      expect(fake.events, isEmpty);

      final confirmation = fixture.confirm(_action, [guest])!;
      final replacement = _fixture({guest: _checked}, fake);
      expect(await replacement.run(confirmation), isFalse);
      expect(fake.events, isEmpty);
      expect(await fixture.run(confirmation), isTrue);
      expect(await fixture.run(confirmation), isFalse);
      expect(fixture.confirm(_action, [guest]), isNull);
      expect(_events(fake), 'recheck:101 submit:101 status:101 reconcile:101');
      expect(fixture.stage(guest), PowerBatchStage.succeeded);
      expect(fixture.stage(blocked), PowerBatchStage.excluded);
    },
  );

  test(
    'runs selected guests in reviewed order with independent results',
    () async {
      final vm = _guest(101);
      final ct = _guest(102);
      final disputed = _guest(103);
      final denied = _guest(104);
      final omitted = _guest(105);
      final fake = _gateway({
        vm: _script(vm, statuses: [_running, _ok]),
        ct: _script(ct, statuses: [_failed]),
        disputed: _script(disputed, wrongReceipt: true),
        denied: _script(
          denied,
          finding: GuestPowerReviewFinding.permissionMissing,
        ),
        omitted: _script(omitted),
      });
      final fixture = _fixture({
        for (final target in [vm, ct, disputed, denied, omitted])
          target: _checked,
      }, fake);
      final consent = fixture.confirm(_action, [denied, disputed, ct, vm])!;
      expect(await fixture.run(consent), isTrue);
      expect(
        _events(fake),
        'recheck:101 submit:101 status:101 status:101 reconcile:101 '
        'recheck:102 submit:102 status:102 reconcile:102 '
        'recheck:103 submit:103 recheck:104',
      );
      expect(fixture.stage(vm), PowerBatchStage.succeeded);
      expect(fixture.stage(ct), PowerBatchStage.failed);
      expect(fixture.stage(disputed), PowerBatchStage.unknown);
      expect(fixture.taskOutcome(disputed), OperationOutcome.unknown);
      expect(
        fixture.preflight(denied),
        GuestPowerReviewFinding.permissionMissing,
      );
      expect(fixture.stage(omitted), PowerBatchStage.reviewed);
      expect(fixture.preflight(omitted), isNull);
    },
  );

  test(
    'marked ready is not enough when current guest identity or inventory changed',
    () async {
      for (final current in [
        _inventory(_guest(101, node: 'PVE-3')),
        _inventory(_guest(101, kind: 'lxc')),
        _inventory(_guest(101, stopped: true)),
        _inventory(
          _guest(101),
          at: _time.subtract(const Duration(milliseconds: 1)),
        ),
        _inventory(_guest(101), at: _time.subtract(const Duration(minutes: 2))),
        _inventory(_guest(101), at: _time.add(const Duration(milliseconds: 1))),
        _inventory(_guest(101), malformed: true),
        Inventory(
          nodes: const [Node(name: 'PVE-2', status: 'online')],
          guests: [
            _guest(101),
            _guest(101, kind: 'lxc'),
          ],
          fetchedAt: _time,
        ),
      ]) {
        final vm = _guest(101);
        final fake = _gateway({vm: _script(vm, recheck: current)});
        final fixture = _fixture({vm: _checked}, fake);
        expect(await fixture.run(fixture.confirm(_action, [vm])!), isTrue);
        expect(_events(fake), 'recheck:101');
        expect(fixture.preflight(vm), isNot(_checked));
        expect(fixture.taskOutcome(vm), isNull);
      }
    },
  );

  test(
    'three running observations mark unknown without a fourth read or another submit',
    () async {
      final vm = _guest(101);
      final fake = _gateway({
        vm: _script(vm, statuses: [_running, _running, _running, _ok]),
      });
      final fixture = _fixture({vm: _checked}, fake);
      expect(await fixture.run(fixture.confirm(_action, [vm])!), isTrue);
      expect(
        _events(fake),
        'recheck:101 submit:101 status:101 status:101 status:101',
      );
      expect(fixture.stage(vm), PowerBatchStage.unknown);
      expect(fixture.taskOutcome(vm), OperationOutcome.unknown);
    },
  );

  test(
    'successful task keeps separate evidence when reconciliation is stale',
    () async {
      final vm = _guest(101);
      final fake = _gateway({
        vm: _script(
          vm,
          reconciled: _inventory(
            _guest(101, stopped: true),
            at: _time.subtract(const Duration(milliseconds: 1)),
          ),
        ),
      });
      final fixture = _fixture({vm: _checked}, fake);
      expect(await fixture.run(fixture.confirm(_action, [vm])!), isTrue);
      expect(fixture.stage(vm), PowerBatchStage.unknown);
      expect(fixture.taskOutcome(vm), OperationOutcome.succeeded);
      expect(_events(fake), 'recheck:101 submit:101 status:101 reconcile:101');
    },
  );

  test(
    'scope changes cancel late preflight and prohibit another target or replay',
    () async {
      for (final after in <PowerBatchFixtureScope?>[
        null,
        (
          session: _scope.session,
          configurationId: _scope.configurationId,
          route: Object(),
          foregroundEpoch: _scope.foregroundEpoch,
          networkEpoch: _scope.networkEpoch,
          authorizationEpoch: _scope.authorizationEpoch,
          observation: _scope.observation,
        ),
        (
          session: _scope.session,
          configurationId: _scope.configurationId,
          route: _scope.route,
          foregroundEpoch: 3,
          networkEpoch: _scope.networkEpoch,
          authorizationEpoch: _scope.authorizationEpoch,
          observation: _scope.observation,
        ),
        (
          session: _scope.session,
          configurationId: _scope.configurationId,
          route: _scope.route,
          foregroundEpoch: _scope.foregroundEpoch,
          networkEpoch: 4,
          authorizationEpoch: _scope.authorizationEpoch,
          observation: _scope.observation,
        ),
        (
          session: _scope.session,
          configurationId: _scope.configurationId,
          route: _scope.route,
          foregroundEpoch: _scope.foregroundEpoch,
          networkEpoch: _scope.networkEpoch,
          authorizationEpoch: _scope.authorizationEpoch,
          observation: 6,
        ),
        (
          session: _scope.session,
          configurationId: _scope.configurationId,
          route: _scope.route,
          foregroundEpoch: _scope.foregroundEpoch,
          networkEpoch: _scope.networkEpoch,
          authorizationEpoch: 5,
          observation: _scope.observation,
        ),
        (
          session: _scope.session,
          configurationId: 'replacement-config',
          route: _scope.route,
          foregroundEpoch: _scope.foregroundEpoch,
          networkEpoch: _scope.networkEpoch,
          authorizationEpoch: _scope.authorizationEpoch,
          observation: _scope.observation,
        ),
        (
          session: (profileId: 'fixture', generation: 9),
          configurationId: _scope.configurationId,
          route: _scope.route,
          foregroundEpoch: _scope.foregroundEpoch,
          networkEpoch: _scope.networkEpoch,
          authorizationEpoch: _scope.authorizationEpoch,
          observation: _scope.observation,
        ),
      ]) {
        final first = _guest(101), second = _guest(102);
        final pending = Completer<Inventory?>();
        PowerBatchFixtureScope? current = _scope;
        final fake = _gateway({
          first: _script(first, recheck: pending.future),
          second: _script(second),
        });
        final fixture = _fixture(
          {first: _checked, second: _checked},
          fake,
          current: () => current,
        );
        final confirmation = fixture.confirm(_action, [first, second])!;
        final run = fixture.run(confirmation);
        expect(await fixture.run(confirmation), isFalse);
        expect(_events(fake), 'recheck:101');
        current = after;
        pending.complete(_inventory(first));
        await run;
        current = _scope;
        expect(await fixture.run(confirmation), isFalse);
        expect(_events(fake), 'recheck:101');
        expect(fixture.taskOutcome(first), isNull);
      }
    },
  );

  test(
    'cancel after synthetic submit retires late receipt as unknown',
    () async {
      final first = _guest(101), second = _guest(102);
      final pending = Completer<String?>();
      final fake = _gateway({
        first: PowerBatchFixtureScript(
          finding: _checked,
          recheck: _inventory(first),
          receipt: pending.future,
          statuses: [_ok],
        ),
        second: _script(second),
      });
      final fixture = _fixture({first: _checked, second: _checked}, fake);
      final confirmation = fixture.confirm(_action, [first, second])!;
      final run = fixture.run(confirmation);
      await Future<void>.delayed(Duration.zero);
      expect(_events(fake), 'recheck:101 submit:101');
      fixture.cancel();
      pending.complete(_receipt(first));
      await run;
      expect(_events(fake), 'recheck:101 submit:101');
      expect(fixture.taskOutcome(first), OperationOutcome.unknown);
      expect(fixture.stage(second), PowerBatchStage.reviewed);
    },
  );

  test('a hung submission times out without reading its late receipt', () async {
    final first = _guest(101), second = _guest(102);
    final pending = Completer<String?>();
    final fake = _gateway({
      first: PowerBatchFixtureScript(
        finding: _checked,
        recheck: _inventory(first),
        receipt: pending.future,
        statuses: [_ok],
      ),
      second: _script(second),
    });
    final fixture = PowerBatchExecutionFixture(
      scope: _scope,
      currentScope: () => _scope,
      action: _action,
      review: {first: _checked, second: _checked},
      gateway: fake,
      clock: () => _time,
      stepTimeout: const Duration(milliseconds: 50),
    );
    expect(
      await fixture.run(fixture.confirm(_action, [first, second])!),
      isTrue,
    );
    pending.complete(_receipt(first));
    await Future<void>.delayed(Duration.zero);
    expect(fixture.stage(first), PowerBatchStage.unknown);
    expect(fixture.stage(second), PowerBatchStage.succeeded);
    expect(
      _events(fake),
      'recheck:101 submit:101 recheck:102 submit:102 status:102 reconcile:102',
    );
  });

  test(
    'unknown PVE status sentinels and warnings are not definitive failures',
    () async {
      for (final message in [
        'unexpected status',
        'unable to get last line from task log - fixture error',
        'WARNINGS: 1',
      ]) {
        final vm = _guest(101);
        final fake = _gateway({
          vm: _script(
            vm,
            statuses: [
              ServerTaskStatus(status: 'stopped', exitStatus: message),
            ],
          ),
        });
        final fixture = _fixture({vm: _checked}, fake);
        expect(await fixture.run(fixture.confirm(_action, [vm])!), isTrue);
        expect(fixture.stage(vm), PowerBatchStage.unknown, reason: message);
        expect(fixture.taskOutcome(vm), OperationOutcome.unknown);
        expect(_events(fake), 'recheck:101 submit:101 status:101');
      }
    },
  );

  test(
    'closing a route during reconciliation preserves only known terminal evidence',
    () async {
      final first = _guest(101), second = _guest(102);
      final pending = Completer<Inventory?>();
      final fake = _gateway({
        first: PowerBatchFixtureScript(
          finding: _checked,
          recheck: _inventory(first),
          receipt: _receipt(first),
          statuses: [_ok],
          reconcile: pending.future,
        ),
        second: _script(second),
      });
      final fixture = _fixture({first: _checked, second: _checked}, fake);
      final run = fixture.run(fixture.confirm(_action, [first, second])!);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.stage(first), PowerBatchStage.awaitingInventory);
      expect(fixture.taskOutcome(first), OperationOutcome.succeeded);
      fixture.cancel();
      pending.complete(_inventory(_guest(101, stopped: true)));
      await run;
      expect(_events(fake), 'recheck:101 submit:101 status:101 reconcile:101');
      expect(fixture.stage(first), PowerBatchStage.unknown);
      expect(fixture.taskOutcome(first), OperationOutcome.succeeded);
      expect(fixture.preflight(second), isNull);
    },
  );

  test(
    'a failed future on an unused fixture row stays in the fixture',
    () async {
      final vm = _guest(101);
      final omitted = _guest(102);
      final errors = <Object>[];
      final finished = Completer<void>();
      runZonedGuarded(() async {
        final rejected = Completer<String?>();
        final fake = _gateway({
          vm: _script(vm),
          omitted: PowerBatchFixtureScript(
            finding: _checked,
            receipt: rejected.future,
          ),
        });
        final fixture = _fixture({vm: _checked, omitted: _checked}, fake);
        final run = fixture.run(fixture.confirm(_action, [vm])!);
        rejected.completeError(StateError('unused synthetic response'));
        await run;
        await Future<void>.delayed(Duration.zero);
        finished.complete();
      }, (error, _) => errors.add(error));
      await finished.future;
      expect(errors, isEmpty);
    },
  );

  test(
    'an ambiguous receipt keeps that VMID locked across drafts on the same fixture gateway',
    () async {
      final first = _guest(101), second = _guest(102);
      final fake = _gateway({
        first: _script(first, wrongReceipt: true),
        second: _script(second),
      });
      final old = _fixture({first: _checked}, fake);
      final replacement = _fixture({first: _checked, second: _checked}, fake);
      final approved = replacement.confirm(_action, [first, second])!;
      final pending = old.run(old.confirm(_action, [first])!);
      expect(await replacement.run(approved), isFalse);
      expect(await pending, isTrue);
      expect(old.stage(first), PowerBatchStage.unknown);
      expect(await replacement.run(approved), isTrue);
      expect(
        replacement.preflight(first),
        GuestPowerReviewFinding.unresolvedOperation,
      );
      expect(replacement.stage(second), PowerBatchStage.succeeded);
      expect(
        _events(fake),
        'recheck:101 submit:101 recheck:102 submit:102 status:102 reconcile:102',
      );
    },
  );

  test('enforces ten distinct originally reviewed targets', () async {
    final first = _guest(101);
    final fake = _gateway({});
    expect(
      () =>
          _fixture({first: _checked, _guest(101, kind: 'lxc'): _checked}, fake),
      throwsArgumentError,
    );
    expect(
      () =>
          _fixture({for (var i = 101; i < 112; i++) _guest(i): _checked}, fake),
      throwsArgumentError,
    );
    expect(fake.events, isEmpty);
  });
}
