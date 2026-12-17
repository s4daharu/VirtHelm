import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_power_recovery_journal.dart';
import 'package:virthelm/core/models.dart';

const _scope = (profileId: 'test-profile', configurationId: 'test-config');
const _guest = Guest(
  node: 'test-node',
  vmid: 101,
  kind: 'qemu',
  name: 'test vm',
  status: 'running',
);
const _receipt =
    'UPID:test-node:00000001:00000002:68E77800:qmshutdown:101:reader@pve:';
const _action = GuestAction.shutdown;
final _now = DateTime.utc(2026, 12, 17);
final _key = List<int>.generate(32, (i) => i + 10);

PowerRecoveryJournal _journal(PowerRecoveryStore store) =>
    PowerRecoveryJournal(store, _key, clock: () => _now);

PowerRecoveryDiskFiles _files() {
  final files = PowerRecoveryDiskFiles.createTemporary();
  addTearDown(files.dispose);
  return files;
}

Inventory _stopped() => Inventory(
  nodes: const [Node(name: 'test-node', status: 'online')],
  guests: const [
    Guest(
      node: 'test-node',
      vmid: 101,
      kind: 'qemu',
      name: 'test vm',
      status: 'stopped',
    ),
  ],
  fetchedAt: _now,
);

void main() {
  test(
    'flushes and reopens an exact committed image, then records an authoritative clear',
    () {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final firstStore = files.open(anchor);
      final first = _journal(firstStore);
      expect(first.condition(_scope, 101), PowerHoldState.unavailable);
      expect(first.initialize(), isTrue);
      expect(anchor.revision, 0);
      final lease = first.reserve(_scope, _guest, _action)!;
      expect(first.recordReceipt(lease, _receipt), isTrue);
      expect(anchor.revision, 2);
      final previous = firstStore.image!;
      expect(previous, isNot(contains('test-node')));
      expect(previous, isNot(contains(_receipt)));

      final restartedStore = files.open(anchor);
      final restarted = _journal(restartedStore);
      expect(restarted.initialize(), isFalse);
      expect(restartedStore.image, previous);
      expect(restarted.condition(_scope, 101), PowerHoldState.blocked);
      expect(first.reserve(_scope, _guest, _action), isNull);
      expect(first.condition(_scope, 101), PowerHoldState.unavailable);
      final read = restarted.beginReconciliation(
        _scope,
        _guest,
        _action,
        receipt: _receipt,
        status: const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
      )!;
      expect(restarted.finishReconciliation(read, _scope, _stopped()), isTrue);
      expect(anchor.revision, 3);
      expect(
        _journal(files.open(anchor)).condition(_scope, 101),
        PowerHoldState.clear,
      );
    },
  );

  test(
    'rejects an older authentic image even though the in-memory codec accepts it',
    () {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final store = files.open(anchor);
      final journal = _journal(store)..initialize();
      final old = store.image!;
      expect(journal.reserve(_scope, _guest, _action), isNotNull);
      final latest = store.image!;
      expect(anchor.revision, 1);
      expect(
        _journal(PowerRecoveryStore.reopen(old)).condition(_scope, 101),
        PowerHoldState.clear,
      );

      files.replacePublishedForFixture(old);
      final restart = _journal(files.open(anchor));
      expect(restart.condition(_scope, 101), PowerHoldState.unavailable);
      expect(restart.initialize(), isFalse);
      expect(restart.reserve(_scope, _guest, _action), isNull);
      expect(anchor.revision, 1);

      files.replacePublishedForFixture(latest);
      expect(
        _journal(files.open(anchor)).condition(_scope, 101),
        PowerHoldState.blocked,
      );
    },
  );

  test(
    'rejects changed bytes and a valid different image at the same revision',
    () {
      final left = _files(), right = _files();
      final anchor = PowerRecoveryAnchor(), otherAnchor = PowerRecoveryAnchor();
      final l = left.open(anchor), r = right.open(otherAnchor);
      final first = _journal(l)..initialize();
      final other = _journal(r)..initialize();
      expect(first.reserve(_scope, _guest, _action), isNotNull);
      expect(
        other.reserve(
          (profileId: 'different-profile', configurationId: 'test-config'),
          _guest,
          _action,
        ),
        isNotNull,
      );
      expect(anchor.revision, otherAnchor.revision);
      final latest = l.image!;
      for (final wrong in [
        r.image!,
        '\ufeff$latest',
        'x' * (16 * 1024 + 1),
        null,
      ]) {
        left.replacePublishedForFixture(wrong);
        expect(
          _journal(left.open(anchor)).condition(_scope, 101),
          PowerHoldState.unavailable,
        );
      }
      left.replacePublishedForFixture(latest);
      expect(
        _journal(left.open(anchor)).condition(_scope, 101),
        PowerHoldState.blocked,
      );
    },
  );

  test(
    'an empty, inaccessible or foreign anchor cannot bootstrap an existing disk fixture',
    () {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final first = _journal(files.open(anchor))..initialize();
      expect(first.reserve(_scope, _guest, _action), isNotNull);
      final foreignFiles = _files();
      final foreign = PowerRecoveryAnchor();
      expect(_journal(foreignFiles.open(foreign)).initialize(), isTrue);
      for (final wrong in [PowerRecoveryAnchor(), foreign]) {
        final restart = _journal(files.open(wrong));
        expect(restart.condition(_scope, 101), PowerHoldState.unavailable);
        expect(restart.initialize(), isFalse);
      }
      anchor.available = false;
      final inaccessible = _journal(files.open(anchor));
      expect(inaccessible.condition(_scope, 101), PowerHoldState.unavailable);
      expect(inaccessible.initialize(), isFalse);
      anchor.available = true;
      expect(inaccessible.condition(_scope, 101), PowerHoldState.blocked);
    },
  );

  test(
    'a staged image is never used if anchoring was refused or interrupted',
    () {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final original = files.open(anchor);
      expect(_journal(original).initialize(), isTrue);
      final initial = original.image;
      final interrupted = _journal(
        files.open(anchor, cut: PowerRecoveryCut.beforeAnchor),
      );
      expect(interrupted.reserve(_scope, _guest, _action), isNull);
      expect(anchor.revision, 0);
      final restartStore = files.open(anchor);
      final restarted = _journal(restartStore);
      expect(restartStore.image, initial);
      expect(restarted.condition(_scope, 101), PowerHoldState.clear);

      anchor.writesEnabled = false;
      expect(restarted.reserve(_scope, _guest, _action), isNull);
      expect(anchor.revision, 0);
      expect(restartStore.image, initial);
      anchor.writesEnabled = true;
      expect(restarted.reserve(_scope, _guest, _action), isNotNull);
      expect(anchor.revision, 1);
    },
  );

  test('anchor advancement without publication fails closed across reopen', () {
    final files = _files();
    final anchor = PowerRecoveryAnchor();
    expect(_journal(files.open(anchor)).initialize(), isTrue);
    final interrupted = _journal(
      files.open(anchor, cut: PowerRecoveryCut.beforeRename),
    );
    expect(interrupted.reserve(_scope, _guest, _action), isNull);
    expect(anchor.revision, 1);
    final afterStore = files.open(anchor);
    final after = _journal(afterStore);
    expect(afterStore.image, isNull);
    expect(after.condition(_scope, 101), PowerHoldState.unavailable);
    expect(after.initialize(), isFalse);
    expect(after.reserve(_scope, _guest, _action), isNull);
  });

  test(
    'a lost reply after rename still leaves the new durable fixture hold',
    () {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      expect(_journal(files.open(anchor)).initialize(), isTrue);
      final interrupted = _journal(
        files.open(anchor, cut: PowerRecoveryCut.afterRename),
      );
      expect(interrupted.reserve(_scope, _guest, _action), isNull);
      expect(anchor.revision, 1);
      final reopened = _journal(files.open(anchor));
      expect(reopened.condition(_scope, 101), PowerHoldState.blocked);
      expect(reopened.reserve(_scope, _guest, _action), isNull);
    },
  );

  test('a lost clear acknowledgement preserves the actual commit boundary', () {
    for (final (cut, state, revision) in [
      (PowerRecoveryCut.beforeAnchor, PowerHoldState.blocked, 2),
      (PowerRecoveryCut.beforeRename, PowerHoldState.unavailable, 3),
      (PowerRecoveryCut.afterRename, PowerHoldState.clear, 3),
    ]) {
      final files = _files();
      final anchor = PowerRecoveryAnchor();
      final first = _journal(files.open(anchor))..initialize();
      expect(
        first.recordReceipt(first.reserve(_scope, _guest, _action)!, _receipt),
        isTrue,
      );
      final interrupted = _journal(files.open(anchor, cut: cut));
      final read = interrupted.beginReconciliation(
        _scope,
        _guest,
        _action,
        receipt: _receipt,
        status: const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
      )!;
      expect(
        interrupted.finishReconciliation(read, _scope, _stopped()),
        isFalse,
        reason: cut.name,
      );
      expect(anchor.revision, revision, reason: cut.name);
      final restarted = _journal(files.open(anchor));
      expect(restarted.condition(_scope, 101), state, reason: cut.name);
      expect(restarted.initialize(), isFalse, reason: cut.name);
    }
  });

  test('opening a replacement retires outstanding reconciliation owners', () {
    final files = _files();
    final anchor = PowerRecoveryAnchor();
    final original = _journal(files.open(anchor))..initialize();
    expect(
      original.recordReceipt(
        original.reserve(_scope, _guest, _action)!,
        _receipt,
      ),
      isTrue,
    );
    final read = original.beginReconciliation(
      _scope,
      _guest,
      _action,
      receipt: _receipt,
      status: const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
    )!;
    final replacement = _journal(files.open(anchor));
    expect(original.finishReconciliation(read, _scope, _stopped()), isFalse);
    expect(replacement.finishReconciliation(read, _scope, _stopped()), isFalse);
    expect(replacement.condition(_scope, 101), PowerHoldState.blocked);
    expect(anchor.revision, 2);
  });
}
