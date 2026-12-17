import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';

import 'support/restore_rehearsal.dart';

final _created = DateTime.utc(2026, 1, 1);
const _trackingWindow = Duration(seconds: 10);

GuestRestorePlanPreflight _plan({
  String kind = 'qemu',
  DateTime? created,
  int target = 901,
  String node = 'lab',
  String storage = 'target',
  String source = 'archive',
  bool clean = true,
}) => GuestRestorePlanPreflight(
  sourceArchive: GuestBackupArchive(
    node: node,
    storage: source,
    volid: '$source:backup/fixture-$kind-101',
    kind: kind,
    vmid: 101,
    createdAt: created ?? _created,
    sizeBytes: 100,
  ),
  targetNode: node,
  targetVmid: target,
  targetStorage: storage,
  status: GuestRestorePlanStatus.preflightComplete,
  sourceVmBackup: RestoreSourceGrant.reported,
  sourceDatastoreAllocateSpace: RestoreSourceGrant.reported,
  sourceArchiveVisible: true,
  sourceStorageUsable: true,
  targetNodeOnline: true,
  targetVmidAvailable: clean,
  targetStorageUsable: true,
  vmAllocateAvailable: true,
  datastoreAllocateSpaceAvailable: true,
  storageReadComplete: true,
);

RestoreRehearsal _rehearse(
  GuestRestorePlanPreflight plan, {
  int reviewObservation = 4,
  Duration Function()? elapsed,
  Duration trackingWindow = _trackingWindow,
  RestoreFixtureReservations? reservations,
  RestoreFixtureOrigin? origin,
}) => RestoreRehearsal(
  plan,
  reviewObservation: reviewObservation,
  elapsed: elapsed ?? () => Duration.zero,
  trackingWindow: trackingWindow,
  reservations: reservations ?? RestoreFixtureReservations(capacity: 1),
  origin: origin ?? RestoreFixtureOrigin(),
);

RestoreRehearsal _sharedReady(
  RestoreFixtureReservations reservations,
  RestoreFixtureOrigin origin, {
  GuestRestorePlanPreflight? plan,
  int observation = 5,
  Duration Function()? elapsed,
}) {
  final review = plan ?? _plan();
  final run = _rehearse(
    review,
    reviewObservation: observation - 1,
    elapsed: elapsed,
    reservations: reservations,
    origin: origin,
  );
  expect(
    run.confirm(
      review.targetVmid.toString(),
      refreshed: review,
      observation: observation,
    ),
    isTrue,
  );
  return run;
}

RestoreRehearsal _ready({String kind = 'qemu', Duration Function()? elapsed}) {
  final plan = _plan(kind: kind);
  final run = _rehearse(plan, elapsed: elapsed);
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
    final run = _rehearse(review);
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
    final run = _rehearse(plan);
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

  for (final (label, first, second) in [
    ('guest kind', _plan(kind: 'qemu'), _plan(kind: 'lxc')),
    ('node', _plan(node: 'lab-b'), _plan(node: 'lab-a')),
    ('source', _plan(source: 'archive-a'), _plan(source: 'archive-b')),
    ('target storage', _plan(storage: 'disk-a'), _plan(storage: 'disk-b')),
  ]) {
    test(
      'confirmed contenders share one cluster VMID regardless of $label',
      () {
        final reservations = RestoreFixtureReservations(capacity: 2);
        final origin = RestoreFixtureOrigin();
        final winner = _sharedReady(reservations, origin, plan: first);
        final loser = _sharedReady(reservations, origin, plan: second);

        expect(winner.submit(observation: 5), isTrue);
        expect(loser.submit(observation: 5), isFalse);
        expect(loser.state, RestoreRehearsalState.reservationBlocked);
        expect(winner.intentCount, 1);
        expect(loser.intentCount, 0);
      },
    );
  }

  test('a contender cannot adopt the winner’s receipt', () {
    final reservations = RestoreFixtureReservations(capacity: 2);
    final origin = RestoreFixtureOrigin();
    final winner = _sharedReady(reservations, origin);
    final loser = _sharedReady(reservations, origin);
    expect(winner.submit(observation: 5), isTrue);
    expect(loser.submit(observation: 5), isFalse);

    final receipt = _receipt();
    winner.acceptReceipt(receipt);
    loser.acceptReceipt(receipt);
    winner.observeTask(receipt, RestoreFixtureTask.succeeded, observation: 6);
    loser.observeTask(receipt, RestoreFixtureTask.succeeded, observation: 6);
    loser.observeInventory([_guest()], complete: true, observation: 7);
    expect(winner.state, RestoreRehearsalState.taskSucceeded);
    expect(loser.state, RestoreRehearsalState.reservationBlocked);
    expect(loser.confirm('901', refreshed: _plan(), observation: 8), isFalse);
    expect(loser.submit(observation: 8), isFalse);
    expect(loser.intentCount, 0);
  });

  test('the same VMID is independent across synthetic origins', () {
    final reservations = RestoreFixtureReservations(capacity: 2);
    final originA = RestoreFixtureOrigin();
    final originB = RestoreFixtureOrigin();

    expect(_sharedReady(reservations, originA).submit(observation: 5), isTrue);
    expect(_sharedReady(reservations, originB).submit(observation: 5), isTrue);
    for (final origin in [originA, originB]) {
      final fresh = _sharedReady(reservations, origin, observation: 10);
      expect(fresh.submit(observation: 10), isFalse);
      expect(fresh.intentCount, 0);
    }
  });

  test('distinct VMIDs share the configured capacity without eviction', () {
    final reservations = RestoreFixtureReservations(capacity: 2);
    final origin = RestoreFixtureOrigin();

    for (final target in [901, 902]) {
      final run = _sharedReady(
        reservations,
        origin,
        plan: _plan(target: target),
      );
      expect(run.submit(observation: 5), isTrue);
    }
    final overflow = _sharedReady(
      reservations,
      RestoreFixtureOrigin(),
      plan: _plan(target: 903),
    );
    expect(overflow.submit(observation: 5), isFalse);
    expect(overflow.state, RestoreRehearsalState.reservationBlocked);
    expect(overflow.intentCount, 0);

    final replay = _sharedReady(reservations, origin, observation: 10);
    expect(replay.submit(observation: 10), isFalse);
    expect(replay.intentCount, 0);
  });

  test('a reservation ledger with no capacity records no intent', () {
    for (final capacity in [0, -1]) {
      final run = _sharedReady(
        RestoreFixtureReservations(capacity: capacity),
        RestoreFixtureOrigin(),
      );
      expect(run.submit(observation: 5), isFalse);
      expect(run.state, RestoreRehearsalState.reservationBlocked);
      expect(run.intentCount, 0);
    }
  });

  test('a pre-submit expiry or stale submission does not consume capacity', () {
    final reservations = RestoreFixtureReservations(capacity: 1);
    final origin = RestoreFixtureOrigin();
    final expired = _sharedReady(reservations, origin)..expire();
    expect(expired.submit(observation: 5), isFalse);
    final stale = _sharedReady(reservations, origin, observation: 6);
    expect(stale.submit(observation: 5), isFalse);
    expect(expired.intentCount + stale.intentCount, 0);

    final run = _sharedReady(reservations, origin, observation: 7);
    expect(run.submit(observation: 7), isTrue);
    expect(run.intentCount, 1);
  });

  for (final result in [
    RestoreFixtureTask.unknown,
    RestoreFixtureTask.failed,
    RestoreFixtureTask.succeeded,
  ]) {
    test('fresh empty inventory cannot release a $result reservation', () {
      final reservations = RestoreFixtureReservations(capacity: 2);
      final origin = RestoreFixtureOrigin();
      final run = _sharedReady(reservations, origin);
      expect(run.submit(observation: 5), isTrue);
      final receipt = _receipt();
      run.acceptReceipt(receipt);
      run.observeTask(receipt, result, observation: 6);
      final expected = switch (result) {
        RestoreFixtureTask.unknown => RestoreRehearsalState.unknown,
        RestoreFixtureTask.failed => RestoreRehearsalState.taskFailed,
        RestoreFixtureTask.succeeded => RestoreRehearsalState.taskSucceeded,
        _ => throw StateError('Not a closed fixture result'),
      };
      expect(run.state, expected);
      run.observeInventory([], complete: true, observation: 7);
      expect(run.state, expected);

      final fresh = _sharedReady(reservations, origin, observation: 8);
      expect(fresh.submit(observation: 8), isFalse);
      expect(fresh.intentCount, 0);
      expect(run.intentCount, 1);
    });
  }

  test('unanswered deadline keeps the target reserved after scope closes', () {
    final reservations = RestoreFixtureReservations(capacity: 2);
    final origin = RestoreFixtureOrigin();
    var elapsed = Duration.zero;
    final run = _sharedReady(reservations, origin, elapsed: () => elapsed);
    expect(run.submit(observation: 5), isTrue);
    elapsed = _trackingWindow;
    expect(run.state, RestoreRehearsalState.unknown);

    final fresh = _sharedReady(reservations, origin, observation: 6);
    expect(fresh.submit(observation: 6), isFalse);
    expect(fresh.intentCount, 0);
    expect(run.intentCount, 1);
  });

  test('a once-observed target is not cleanup evidence', () {
    final reservations = RestoreFixtureReservations(capacity: 2);
    final origin = RestoreFixtureOrigin();
    final run = _sharedReady(reservations, origin);
    expect(run.submit(observation: 5), isTrue);
    final receipt = _receipt();
    run.acceptReceipt(receipt);
    run.observeTask(receipt, RestoreFixtureTask.succeeded, observation: 6);
    run.observeInventory([_guest()], complete: true, observation: 7);
    expect(run.state, RestoreRehearsalState.targetObserved);

    run.observeInventory([], complete: true, observation: 8);
    run.expire();
    expect(run.state, RestoreRehearsalState.targetObserved);
    final fresh = _sharedReady(reservations, origin, observation: 9);
    expect(fresh.submit(observation: 9), isFalse);
    expect(fresh.intentCount, 0);
    expect(run.intentCount, 1);
  });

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
      final invalid = _rehearse(plan, reviewObservation: -1);
      expect(invalid.confirm('901', refreshed: plan, observation: 1), isFalse);
      expect(invalid.submit(observation: 1), isFalse);
      expect(invalid.intentCount, 0);

      final fresh = _rehearse(plan, reviewObservation: 0);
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

  test('the receipt deadline is measured from the accepted intent', () {
    var elapsed = Duration.zero;
    final run = _ready(elapsed: () => elapsed);
    elapsed = const Duration(seconds: 30);
    expect(run.submit(observation: 5), isTrue);

    elapsed = const Duration(seconds: 39);
    expect(run.state, RestoreRehearsalState.awaitingReceipt);

    elapsed = const Duration(seconds: 40);
    run.acceptReceipt(_receipt());
    // The late receipt must close the window at input, not on the next read.
    elapsed = const Duration(milliseconds: 39500);
    expect(run.state, RestoreRehearsalState.unknown);
    run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 6);
    run.observeInventory([_guest()], complete: true, observation: 7);
    expect(run.state, RestoreRehearsalState.unknown);
    expect(run.submit(observation: 7), isFalse);
    expect(run.intentCount, 1);
  });

  test('running task updates do not extend the tracking deadline', () {
    var elapsed = Duration.zero;
    final run = _ready(elapsed: () => elapsed);
    expect(run.submit(observation: 5), isTrue);
    run.acceptReceipt(_receipt());

    elapsed = _trackingWindow - const Duration(microseconds: 1);
    run.observeTask(_receipt(), RestoreFixtureTask.running, observation: 6);
    expect(run.state, RestoreRehearsalState.tracking);

    elapsed = _trackingWindow;
    run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 7);
    expect(run.state, RestoreRehearsalState.unknown);
    expect(run.submit(observation: 7), isFalse);
    expect(run.intentCount, 1);
  });

  for (final result in RestoreFixtureTask.values.where(
    (result) =>
        result == RestoreFixtureTask.succeeded ||
        result == RestoreFixtureTask.failed,
  )) {
    test('deadline keeps task ${result.name} but blocks late inventory', () {
      var elapsed = Duration.zero;
      final run = _ready(elapsed: () => elapsed);
      expect(run.submit(observation: 5), isTrue);
      run.acceptReceipt(_receipt());

      elapsed = _trackingWindow - const Duration(microseconds: 1);
      run.observeTask(_receipt(), result, observation: 6);
      final expected = result == RestoreFixtureTask.succeeded
          ? RestoreRehearsalState.taskSucceeded
          : RestoreRehearsalState.taskFailed;
      expect(run.state, expected);

      elapsed = _trackingWindow;
      run.observeInventory([_guest()], complete: true, observation: 7);
      expect(run.state, expected);
      expect(run.submit(observation: 7), isFalse);
      expect(run.intentCount, 1);
    });
  }

  test('a stopped target observed before the deadline remains known', () {
    var elapsed = Duration.zero;
    final run = _ready(elapsed: () => elapsed);
    expect(run.submit(observation: 5), isTrue);
    run.acceptReceipt(_receipt());
    run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 6);

    elapsed = _trackingWindow - const Duration(microseconds: 1);
    run.observeInventory([_guest()], complete: true, observation: 7);
    expect(run.state, RestoreRehearsalState.targetObserved);

    elapsed = _trackingWindow;
    expect(run.state, RestoreRehearsalState.targetObserved);
  });

  test('an awaiting run expires even without new evidence', () {
    var elapsed = Duration.zero;
    final run = _ready(elapsed: () => elapsed);
    expect(run.submit(observation: 5), isTrue);
    expect(run.state, RestoreRehearsalState.awaitingReceipt);

    elapsed = _trackingWindow;
    expect(run.state, RestoreRehearsalState.unknown);
    expect(run.intentCount, 1);
  });

  test('a nonpositive tracking window cannot issue a synthetic intent', () {
    final plan = _plan();
    for (final window in [Duration.zero, const Duration(microseconds: -1)]) {
      final run = _rehearse(plan, trackingWindow: window);
      expect(run.confirm('901', refreshed: plan, observation: 5), isFalse);
      expect(run.submit(observation: 5), isFalse);
      expect(run.state, RestoreRehearsalState.expired);
      expect(run.intentCount, 0);
    }
  });

  test('a negative clock at submission cannot issue a synthetic intent', () {
    var elapsed = const Duration(microseconds: -1);
    final run = _ready(elapsed: () => elapsed);
    expect(run.submit(observation: 5), isFalse);
    expect(run.state, RestoreRehearsalState.expired);

    elapsed = Duration.zero;
    expect(run.submit(observation: 5), isFalse);
    expect(run.intentCount, 0);
  });

  test('clock regression during tracking permanently blocks promotion', () {
    var elapsed = Duration.zero;
    final run = _ready(elapsed: () => elapsed);
    expect(run.submit(observation: 5), isTrue);
    run.acceptReceipt(_receipt());

    elapsed = const Duration(seconds: 2);
    run.observeTask(_receipt(), RestoreFixtureTask.running, observation: 6);
    expect(run.state, RestoreRehearsalState.tracking);

    elapsed = const Duration(seconds: 1);
    run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 7);
    elapsed = const Duration(seconds: 3);
    run.observeTask(_receipt(), RestoreFixtureTask.succeeded, observation: 8);
    expect(run.state, RestoreRehearsalState.unknown);
    expect(run.submit(observation: 8), isFalse);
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
