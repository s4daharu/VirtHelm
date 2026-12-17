import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_power_recovery_journal.dart';
import 'package:virthelm/core/models.dart';

const _scope = (
  profileId: 'sample-private-profile',
  configurationId: 'sample-binding',
);
const _changed = (
  profileId: 'sample-private-profile',
  configurationId: 'replacement-binding',
);
const _other = (
  profileId: 'other-private-profile',
  configurationId: 'sample-binding',
);
const _action = GuestAction.shutdown;
const _vm = Guest(
  node: 'private-node',
  vmid: 101,
  kind: 'qemu',
  name: 'private guest name',
  status: 'running',
);
const _upid =
    'UPID:private-node:00000001:00000002:68E77800:qmshutdown:101:private-user@pve:';
const _done = ServerTaskStatus(status: 'stopped', exitStatus: 'OK');
final _key = List<int>.generate(32, (i) => i + 10);
final _now = DateTime.utc(2026, 12, 17, 12);

PowerRecoveryJournal _open(
  PowerRecoveryStore store, {
  List<int>? key,
  DateTime Function()? clock,
}) => PowerRecoveryJournal(store, key ?? _key, clock: clock ?? () => _now);

Inventory _result({DateTime? at, Guest? guest, bool malformed = false}) =>
    Inventory(
      nodes: const [Node(name: 'private-node', status: 'online')],
      guests: [guest ?? _guest(101, status: 'stopped')],
      fetchedAt: at ?? _now,
      malformedGuestRecords: malformed ? 1 : 0,
    );

Guest _guest(
  int vmid, {
  String node = 'private-node',
  String kind = 'qemu',
  String name = 'private guest name',
  String status = 'running',
}) => Guest(node: node, vmid: vmid, kind: kind, name: name, status: status);

PowerRecoveryTicket? _proof(
  PowerRecoveryJournal journal, {
  PowerRecoveryScope scope = _scope,
  Guest guest = _vm,
  GuestAction action = _action,
  String receipt = _upid,
  ServerTaskStatus status = _done,
}) => journal.beginReconciliation(
  scope,
  guest,
  action,
  receipt: receipt,
  status: status,
);

void main() {
  test(
    'persist before issuing a fixture lease and never reopen missing storage as empty',
    () {
      final fresh = PowerRecoveryStore.fresh();
      final first = _open(fresh);
      expect(first.condition(_scope, 101), PowerHoldState.unavailable);
      expect(first.reserve(_scope, _vm, _action), isNull);

      fresh.writesEnabled = false;
      expect(first.initialize(), isFalse);
      fresh.writesEnabled = true;
      expect(first.initialize(), isTrue);
      expect(first.initialize(), isFalse);
      expect(first.condition(_scope, 101), PowerHoldState.clear);
      fresh.writesEnabled = false;
      expect(first.reserve(_scope, _vm, _action), isNull);
      expect(first.condition(_scope, 101), PowerHoldState.clear);
      fresh.writesEnabled = true;
      expect(first.reserve(_scope, _vm, _action), isNotNull);

      final missing = _open(PowerRecoveryStore.reopen(null));
      expect(missing.condition(_scope, 101), PowerHoldState.unavailable);
      expect(missing.initialize(), isFalse);
      expect(missing.reserve(_scope, _vm, _action), isNull);
    },
  );

  test(
    'a missing or unrecorded receipt survives restart as an unresolved hold',
    () {
      final store = PowerRecoveryStore.fresh();
      final first = _open(store)..initialize();
      final lease = first.reserve(_scope, _vm, _action)!;
      store.writesEnabled = false;
      expect(first.recordReceipt(lease, _upid), isFalse);
      store.writesEnabled = true;
      expect(
        first.recordReceipt(lease, _upid),
        isFalse,
        reason: 'one consumed callback',
      );
      first.close();
      final reopened = _open(PowerRecoveryStore.reopen(store.image));
      expect(reopened.condition(_scope, 101), PowerHoldState.blocked);
      expect(reopened.condition(_changed, 101), PowerHoldState.blocked);
      expect(reopened.condition(_other, 101), PowerHoldState.clear);
      expect(reopened.reserve(_changed, _vm, _action), isNull);
      expect(reopened.reserve(_scope, _vm, _action), isNull);
      expect(reopened.recordReceipt(lease, _upid), isFalse);
      expect(_proof(reopened), isNull);
    },
  );

  test(
    'the authenticated codec stores no free-form identity or token material',
    () {
      final store = PowerRecoveryStore.fresh();
      final first = _open(store)..initialize();
      final lease = first.reserve(_scope, _vm, _action)!;
      expect(first.recordReceipt(lease, _upid), isTrue);
      final original = store.image!;
      for (final clear in [
        _scope.profileId,
        _scope.configurationId,
        _vm.name,
        _vm.node,
        'private-user',
        _action.name,
        _upid,
        'qemu',
        'UPID',
      ]) {
        expect(original, isNot(contains(clear)));
      }
      expect(
        _open(PowerRecoveryStore.reopen(original)).condition(_scope, 101),
        PowerHoldState.blocked,
      );

      final replacement = original.endsWith('0') ? '1' : '0';
      for (final data in [
        '',
        '[]',
        original.substring(0, original.length - 1),
        original.substring(0, original.length - 1) + replacement,
        'X' * (16 * 1024 + 1),
      ]) {
        final corrupt = PowerRecoveryStore.reopen(data);
        final invalid = _open(corrupt);
        expect(invalid.condition(_scope, 101), PowerHoldState.unavailable);
        expect(invalid.initialize(), isFalse);
        expect(invalid.reserve(_scope, _vm, _action), isNull);
        expect(corrupt.image, data);
      }
      final rotated = _open(
        PowerRecoveryStore.reopen(original),
        key: List.filled(32, 4),
      );
      expect(rotated.condition(_scope, 101), PowerHoldState.unavailable);
      expect(rotated.initialize(), isFalse);
    },
  );

  test(
    'a recorded task survives restart but is necessary, never authorization to replay',
    () {
      final store = PowerRecoveryStore.fresh();
      final first = _open(store)..initialize();
      final lease = first.reserve(_scope, _vm, _action)!;
      expect(first.recordReceipt(lease, _upid), isTrue);
      expect(first.recordReceipt(lease, _upid), isFalse);
      first.close();
      final restartedStore = PowerRecoveryStore.reopen(store.image);
      final reopened = _open(restartedStore);

      for (final rejected in [
        _proof(reopened, scope: _other),
        _proof(reopened, scope: _changed),
        _proof(reopened, guest: _guest(101, kind: 'lxc')),
        _proof(reopened, guest: _guest(101, node: 'moved-node')),
        _proof(reopened, guest: _guest(101, name: 'changed name')),
        _proof(reopened, action: GuestAction.stop),
        _proof(reopened, receipt: _upid.replaceFirst('00000001', '00000003')),
        _proof(reopened, status: const ServerTaskStatus(status: 'running')),
        _proof(
          reopened,
          status: const ServerTaskStatus(
            status: 'stopped',
            exitStatus: 'unexpected status',
          ),
        ),
      ]) {
        expect(rejected, isNull);
      }
      expect(
        _proof(
          reopened,
          status: ServerTaskStatus(status: 'stopped', exitStatus: 'x' * 513),
        ),
        isNull,
      );
      expect(reopened.condition(_scope, 101), PowerHoldState.blocked);
      expect(reopened.reserve(_scope, _vm, _action), isNull);
      final read = _proof(reopened)!;
      expect(reopened.finishReconciliation(read, _scope, _result()), isTrue);
      expect(reopened.condition(_scope, 101), PowerHoldState.clear);
      expect(
        _open(
          PowerRecoveryStore.reopen(restartedStore.image),
        ).condition(_scope, 101),
        PowerHoldState.clear,
      );
    },
  );

  test(
    'unacceptable inventory, wrong scope and store failure cannot unlock a terminal receipt',
    () {
      final store = PowerRecoveryStore.fresh();
      final journal = _open(store)..initialize();
      expect(
        journal.recordReceipt(journal.reserve(_scope, _vm, _action)!, _upid),
        isTrue,
      );
      for (final (scope, inventory) in [
        (_scope, null),
        (_scope, _result(at: _now.subtract(const Duration(microseconds: 1)))),
        (_scope, _result(guest: _vm)),
        (
          _scope,
          _result(
            guest: _guest(101, node: 'moved-node', status: 'stopped'),
          ),
        ),
        (_scope, _result(malformed: true)),
        (_changed, _result()),
      ]) {
        final ticket = _proof(journal)!;
        expect(journal.finishReconciliation(ticket, scope, inventory), isFalse);
        expect(
          journal.finishReconciliation(ticket, _scope, _result()),
          isFalse,
        );
        expect(journal.condition(_scope, 101), PowerHoldState.blocked);
      }
      final deniedWrite = _proof(journal)!;
      store.writesEnabled = false;
      expect(
        journal.finishReconciliation(deniedWrite, _scope, _result()),
        isFalse,
      );
      store.writesEnabled = true;
      final failedTask = _proof(
        journal,
        status: const ServerTaskStatus(status: 'stopped', exitStatus: 'ERROR'),
      )!;
      expect(
        journal.finishReconciliation(failedTask, _scope, _result(guest: _vm)),
        isTrue,
      );
    },
  );

  test(
    'late read owners cannot release a newer reservation for the same VMID',
    () {
      final store = PowerRecoveryStore.fresh();
      final first = _open(store)..initialize();
      expect(
        first.recordReceipt(first.reserve(_scope, _vm, _action)!, _upid),
        isTrue,
      );
      final oldRead = _proof(first)!;
      final other = _open(store);
      expect(other.finishReconciliation(oldRead, _scope, _result()), isFalse);
      expect(first.finishReconciliation(oldRead, _scope, _result()), isFalse);
      final newerRead = _proof(other)!;
      expect(other.finishReconciliation(newerRead, _scope, _result()), isTrue);
      expect(other.reserve(_scope, _vm, _action), isNotNull);
      expect(first.finishReconciliation(oldRead, _scope, _result()), isFalse);
      expect(first.condition(_scope, 101), PowerHoldState.unavailable);
      expect(other.condition(_scope, 101), PowerHoldState.blocked);
    },
  );

  test(
    'owner retirement inside evidence validation still prevents committing',
    () {
      for (final replaceOwner in [false, true]) {
        final store = PowerRecoveryStore.fresh();
        var retireOnClock = false;
        PowerRecoveryJournal? replacement;
        late final PowerRecoveryJournal original;
        original = _open(
          store,
          clock: () {
            if (retireOnClock) {
              retireOnClock = false;
              if (replaceOwner) {
                replacement = _open(store);
              } else {
                original.close();
              }
            }
            return _now;
          },
        )..initialize();
        expect(
          original.recordReceipt(
            original.reserve(_scope, _vm, _action)!,
            _upid,
          ),
          isTrue,
        );
        final ticket = _proof(original)!;
        final before = store.image;
        retireOnClock = true;
        expect(
          original.finishReconciliation(ticket, _scope, _result()),
          isFalse,
          reason: 'replaceOwner=$replaceOwner',
        );
        expect(store.image, before);
        expect(
          (replacement ?? _open(store)).condition(_scope, 101),
          PowerHoldState.blocked,
        );
      }
    },
  );

  test('oversized inventory cannot corroborate the operation', () {
    final store = PowerRecoveryStore.fresh();
    final journal = _open(store)..initialize();
    expect(
      journal.recordReceipt(journal.reserve(_scope, _vm, _action)!, _upid),
      isTrue,
    );
    final oversized = Inventory(
      nodes: const [Node(name: 'private-node', status: 'online')],
      guests: [
        _guest(101, status: 'stopped'),
        ...List.filled(8192, _guest(102)),
      ],
      fetchedAt: _now,
    );
    expect(
      journal.finishReconciliation(_proof(journal)!, _scope, oversized),
      isFalse,
    );
    expect(journal.condition(_scope, 101), PowerHoldState.blocked);
  });

  test(
    'refuses new entries at the fixed bound without evicting unresolved guests',
    () {
      final store = PowerRecoveryStore.fresh();
      final journal = _open(store)..initialize();
      for (var vmid = 101; vmid < 133; vmid++) {
        expect(journal.reserve(_scope, _guest(vmid), _action), isNotNull);
      }
      final previous = store.image;
      expect(journal.reserve(_scope, _guest(133), _action), isNull);
      expect(journal.reserve(_other, _guest(133), _action), isNull);
      expect(store.image, previous);
      final restarted = _open(PowerRecoveryStore.reopen(previous));
      expect(restarted.condition(_scope, 101), PowerHoldState.blocked);
      expect(restarted.condition(_scope, 132), PowerHoldState.blocked);
      expect(restarted.reserve(_scope, _guest(133), _action), isNull);
    },
  );

  test('does not persist lookalikes, templates or unsupported identity', () {
    final store = PowerRecoveryStore.fresh();
    final journal = _open(store)..initialize();
    for (final guest in [
      _guest(101, node: 'localhost'),
      _guest(101, kind: 'node'),
      _guest(0),
      _guest(1000000000),
      _guest(101, status: 'stopped'),
      const Guest(
        node: 'a',
        vmid: 101,
        kind: 'qemu',
        name: 'a',
        status: 'running',
        isTemplate: true,
      ),
    ]) {
      expect(journal.reserve(_scope, guest, _action), isNull);
    }
    expect(journal.condition(_scope, 101), PowerHoldState.clear);
  });
}
