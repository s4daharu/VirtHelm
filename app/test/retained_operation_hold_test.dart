import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/retained_operation_hold.dart';

final _lineage = (installation: '1' * 64, enrollment: '2' * 64);
final _differentLineage = (installation: '1' * 64, enrollment: 'd' * 64);
final _virgin = RetainedHoldImage(
  lineage: _lineage,
  revision: 0,
  digest: '3' * 64,
  hold: null,
);
const _guest = Guest(
  node: 'proof-node',
  vmid: 81,
  kind: 'qemu',
  name: 'Private fixture guest',
  status: 'running',
);
const _otherGuest = Guest(
  node: 'different-node',
  vmid: 109,
  kind: 'lxc',
  name: 'Different guest',
  status: 'running',
);

RetainedPowerReview _review({
  RetainedHoldLineage? lineage,
  String profile = 'fixture-elected',
  String? sessionProfile,
  String? configuration,
  String? reservation,
  String? targetBinding,
  int edition = 1,
  int generation = 4,
  Guest guest = _guest,
  GuestPowerReviewFinding finding = GuestPowerReviewFinding.checkedMatch,
}) => RetainedPowerReview(
  lineage: lineage ?? _lineage,
  connection: (profileId: profile, configurationId: configuration ?? 'a' * 64),
  session: (profileId: sessionProfile ?? profile, generation: generation),
  credentialEdition: edition,
  foregroundReview: Object(),
  guest: guest,
  action: GuestAction.shutdown,
  finding: finding,
  reservation: reservation ?? '4' * 64,
  targetBinding: targetBinding ?? '5' * 64,
);

RetainedHoldImage _copy(RetainedHoldImage value) => RetainedHoldImage(
  lineage: value.lineage,
  revision: value.revision,
  digest: value.digest,
  hold: value.hold,
);

class _Store implements RetainedHoldTransactions {
  final events = <String>[];
  int compareCalls = 0;
  RetainedHoldImage? image = _virgin;
  bool echo = false;
  bool bypassPermit = false;
  bool busy = false;
  Completer<void>? beforePermit;
  bool throwOnOpen = false;
  final Completer<void> writing = Completer<void>();
  FutureOr<RetainedHoldWrite> Function(RetainedHoldImage, RetainedOpaqueHold)?
  save;

  @override
  Future<RetainedHoldImage?> reopen() async {
    events.add('reopen');
    if (throwOnOpen) throw StateError('Unknown store observation.');
    final value = image;
    return value == null || echo ? value : _copy(value);
  }

  RetainedHoldImage write(RetainedHoldImage previous, RetainedOpaqueHold hold) {
    final successor = RetainedHoldImage(
      lineage: previous.lineage,
      revision: previous.revision + 1,
      digest: '9' * 64,
      hold: hold,
    );
    image = successor;
    return successor;
  }

  @override
  Future<RetainedHoldWrite> compareAndReserve(
    RetainedHoldImage expected,
    RetainedOpaqueHold hold,
    RetainedReservationPermit permit,
  ) async {
    compareCalls++;
    if (!writing.isCompleted) writing.complete();
    if (beforePermit != null) await beforePermit!.future;
    final current = image;
    if (busy ||
        current == null ||
        current.lineage != expected.lineage ||
        current.revision != expected.revision ||
        current.digest != expected.digest ||
        current.hold != expected.hold ||
        (!bypassPermit && !permit.consume(expected, hold))) {
      return const RetainedHoldNotConfirmed(
        RetainedHoldWriteFailure.notDispatched,
      );
    }
    busy = true;
    events.add('reserve');
    try {
      final override = save;
      return override == null
          ? RetainedHoldCommitted(expected, write(expected, hold))
          : await override(expected, hold);
    } finally {
      busy = false;
    }
  }
}

void main() {
  late _Store store;
  late RetainedPowerReview? current;
  RetainedOperationHold open() => RetainedOperationHold(
    enrollment: _lineage,
    enrolledProfileId: 'fixture-elected',
    store: store,
    currentReview: () => current,
  );

  setUp(() {
    store = _Store();
    current = _review();
  });

  test(
    'exact commit and independently reopened hold are required before inert proof',
    () async {
      final coordinator = open();
      final review = current!;
      expect(await coordinator.inspect(review), RetainedHoldCondition.ready);
      expect(store.events, ['reopen']);
      store.events.clear();
      final proof = await coordinator.reserve(review);
      expect(proof, isNotNull);
      expect(store.events, ['reopen', 'reserve', 'reopen']);
      expect(store.image?.hold, (
        reservation: review.reservation,
        targetBinding: review.targetBinding,
      ));
      expect(await proof!.confirmObservation(), RetainedInertResult.observed);
      expect(store.events, ['reopen', 'reserve', 'reopen', 'reopen']);
      expect(await proof.confirmObservation(), RetainedInertResult.used);
      expect(await coordinator.inspect(review), RetainedHoldCondition.held);
      expect(await coordinator.reserve(review), isNull);
      expect(store.events.where((event) => event == 'reserve'), hasLength(1));
    },
  );

  test(
    'fresh owner after a rotation or different guest finds the same domain still held',
    () async {
      final proof = await open().reserve(current!);
      expect(proof, isNotNull);
      current = _review(
        edition: 2,
        configuration: 'b' * 64,
        guest: _otherGuest,
      );
      final reopened = open();
      expect(await reopened.inspect(current!), RetainedHoldCondition.held);
      expect(await reopened.reserve(current!), isNull);
      expect(
        await proof!.confirmObservation(),
        RetainedInertResult.unavailable,
      );
      expect(store.events.where((event) => event == 'reserve'), hasLength(1));
    },
  );

  test(
    'another saved profile or enrollment cannot inspect or reserve this domain',
    () async {
      final unrelated = [
        _review(profile: 'alias-for-same-machine'),
        _review(lineage: _differentLineage),
        _review(sessionProfile: 'other-session-profile'),
        _review(edition: 0),
        _review(generation: -1),
        _review(
          guest: const Guest(
            node: 'localhost',
            vmid: 81,
            kind: 'qemu',
            name: 'synthetic invalid node',
            status: 'running',
          ),
        ),
      ];
      for (final review in unrelated) {
        current = review;
        final coordinator = open();
        expect(
          await coordinator.inspect(review),
          RetainedHoldCondition.unavailable,
        );
        expect(await coordinator.reserve(review), isNull);
      }
      expect(store.events, isEmpty);
    },
  );

  test(
    'missing, corrupt or differently enrolled state never opens as empty',
    () async {
      for (final image in [
        null,
        RetainedHoldImage(
          lineage: _differentLineage,
          revision: 0,
          digest: '7' * 64,
          hold: null,
        ),
        RetainedHoldImage(
          lineage: _lineage,
          revision: 1,
          digest: '7' * 64,
          hold: null,
        ),
        RetainedHoldImage(
          lineage: _lineage,
          revision: 0,
          digest: 'bad',
          hold: null,
        ),
      ]) {
        store.image = image;
        final coordinator = open();
        expect(
          await coordinator.inspect(current!),
          RetainedHoldCondition.unavailable,
        );
        expect(await coordinator.reserve(current!), isNull);
      }
      expect(store.events, isNot(contains('reserve')));
    },
  );

  test(
    'positive-looking acknowledgement cannot replace independent read-back',
    () async {
      store.save = (before, candidate) {
        final claimed = store.write(before, candidate);
        store.image = before;
        return RetainedHoldCommitted(before, claimed);
      };
      final coordinator = open();
      expect(await coordinator.reserve(current!), isNull);
      expect(
        await coordinator.inspect(current!),
        RetainedHoldCondition.unavailable,
      );
      expect(await coordinator.reserve(current!), isNull);
      expect(store.events.where((event) => event == 'reserve'), hasLength(1));
    },
  );

  test(
    'a freshly reopened hold must match exact reservation and envelope',
    () async {
      store.save = (before, candidate) {
        final committed = store.write(before, candidate);
        store.image = RetainedHoldImage(
          lineage: committed.lineage,
          revision: committed.revision,
          digest: '6' * 64,
          hold: committed.hold,
        );
        return RetainedHoldCommitted(before, committed);
      };
      expect(await open().reserve(current!), isNull);
      expect(await open().inspect(current!), RetainedHoldCondition.held);
    },
  );

  test(
    'an acknowledgement that lost write confirmation never issues proof',
    () async {
      store.save = (before, candidate) {
        store.write(before, candidate);
        return const RetainedHoldNotConfirmed(
          RetainedHoldWriteFailure.uncertain,
        );
      };
      final coordinator = open();
      expect(await coordinator.reserve(current!), isNull);
      expect(await coordinator.reserve(current!), isNull);
      expect(await open().inspect(current!), RetainedHoldCondition.held);
      expect(store.events.where((event) => event == 'reserve'), hasLength(1));
    },
  );

  test(
    'ambiguous write with a missing witness blocks retry and a reset stays unavailable',
    () async {
      store.save = (_, _) {
        store.image = null;
        throw StateError('Possible interrupted local write');
      };
      final coordinator = open();
      expect(await coordinator.reserve(current!), isNull);
      expect(await coordinator.reserve(current!), isNull);
      expect(await open().inspect(current!), RetainedHoldCondition.unavailable);
      expect(await open().reserve(current!), isNull);
      expect(store.events.where((event) => event == 'reserve'), hasLength(1));
    },
  );

  test(
    'a competing submission and retirement while reserve is queued issue no proof',
    () async {
      final delayed = Completer<void>();
      store.save = (before, candidate) async {
        await delayed.future;
        return RetainedHoldCommitted(before, store.write(before, candidate));
      };
      final coordinator = open();
      final original = current!;
      final first = coordinator.reserve(original);
      await store.writing.future.timeout(const Duration(seconds: 2));
      expect(await coordinator.reserve(original), isNull);
      current = _review(edition: 2);
      coordinator.retire();
      current = original;
      delayed.complete();
      expect(await first, isNull);
      expect(await open().inspect(current!), RetainedHoldCondition.held);
      expect(store.events.where((event) => event == 'reserve'), hasLength(1));
    },
  );

  test(
    'inert confirmation checks store loss and never resumes after an unknown read',
    () async {
      final proof = (await open().reserve(current!))!;
      final saved = store.image;
      store.throwOnOpen = true;
      expect(await proof.confirmObservation(), RetainedInertResult.unavailable);
      store.image = saved;
      store.throwOnOpen = false;
      expect(await proof.confirmObservation(), RetainedInertResult.used);
    },
  );

  test(
    'returning writer-owned acknowledgement memory does not count as reopen',
    () async {
      store.echo = true;
      expect(await open().reserve(current!), isNull);
      expect(await open().inspect(current!), RetainedHoldCondition.held);
    },
  );
  test(
    'a permit is checked at local dispatch after queue scope may have changed',
    () async {
      final delayed = store.beforePermit = Completer<void>();
      final coordinator = open();
      final first = coordinator.reserve(current!);
      await store.writing.future.timeout(const Duration(seconds: 2));
      coordinator.retire();
      delayed.complete();
      expect(await first, isNull);
      expect(store.events, isNot(contains('reserve')));
      expect(store.image?.hold, isNull);
    },
  );

  test(
    'an apparent positive write without consuming its permit gives no proof',
    () async {
      store.bypassPermit = true;
      expect(await open().reserve(current!), isNull);
      expect(await open().inspect(current!), RetainedHoldCondition.held);
    },
  );

  test(
    'a stale review object cannot identify a new scoped action of the same shape',
    () async {
      final previous = current!;
      current = _review();
      final coordinator = open();
      expect(
        await coordinator.inspect(previous),
        RetainedHoldCondition.unavailable,
      );
      expect(await coordinator.reserve(previous), isNull);
      expect(store.events, isEmpty);
    },
  );
  test(
    'two owners observing one empty predecessor cannot both reserve it',
    () async {
      final freezeBoth = store.beforePermit = Completer<void>();
      final first = open();
      final second = open();
      final results = [first.reserve(current!), second.reserve(current!)];
      await store.writing.future.timeout(const Duration(seconds: 2));
      freezeBoth.complete();
      final replies = await Future.wait(results);
      expect(replies.whereType<RetainedInertApproval>(), hasLength(1));
      expect(store.events.where((event) => event == 'reserve'), hasLength(1));
      expect(await open().inspect(current!), RetainedHoldCondition.held);
    },
  );

  test(
    'an exact-looking successor cannot be attributed to a wrong predecessor',
    () async {
      store.save = (before, candidate) => RetainedHoldCommitted(
        RetainedHoldImage(
          lineage: before.lineage,
          revision: before.revision,
          digest: '6' * 64,
          hold: before.hold,
        ),
        store.write(before, candidate),
      );
      expect(await open().reserve(current!), isNull);
      expect(await open().inspect(current!), RetainedHoldCondition.held);
    },
  );

  test(
    'retirement during the foreground observation prevents local reservation',
    () async {
      late RetainedOperationHold coordinator;
      coordinator = RetainedOperationHold(
        enrollment: _lineage,
        enrolledProfileId: 'fixture-elected',
        store: store,
        currentReview: () {
          coordinator.retire();
          return current;
        },
      );
      expect(await coordinator.reserve(current!), isNull);
      expect(store.events, isEmpty);
    },
  );
  test(
    'a synchronous nested reserve never attempts a second compare',
    () async {
      late RetainedOperationHold coordinator;
      Future<RetainedInertApproval?>? nested;
      var entered = false;
      final review = current!;
      coordinator = RetainedOperationHold(
        enrollment: _lineage,
        enrolledProfileId: 'fixture-elected',
        store: store,
        currentReview: () {
          if (!entered) {
            entered = true;
            nested = coordinator.reserve(review);
          }
          return review;
        },
      );
      final outer = await coordinator.reserve(review);
      final inner = await nested!;
      expect(
        store.compareCalls,
        1,
        reason: 'A failed compare still counts as a storage attempt.',
      );
      expect(outer, isNotNull);
      expect(inner, isNull);
    },
  );
  test(
    'shared scenarios keep a lost-ACK hold across credential rotation',
    () async {
      final rows = File('test/support/retained_hold_scenarios.tsv')
          .readAsLinesSync()
          .where((row) => !row.startsWith('#'))
          .map((row) => row.split('\t'))
          .toList(growable: false);
      expect(rows, hasLength(2));
      expect(rows.map((row) => row.first).toSet(), {
        'lost-ack-then-rotate',
        'lost-ack-unavailable-then-rotate',
      });
      for (final expected in rows) {
        expect(expected, hasLength(5));
        final scenario = expected.first;
        store = _Store();
        current = _review();
        store.save = (before, candidate) {
          store.write(before, candidate);
          return const RetainedHoldNotConfirmed(
            RetainedHoldWriteFailure.uncertain,
          );
        };

        final original = open();
        final first = await original.reserve(current!);
        final actual = [
          scenario,
          first == null ? 'not-confirmed' : 'unexpected-proof',
        ];
        if (scenario == 'lost-ack-unavailable-then-rotate') {
          store.throwOnOpen = true;
          final interrupted = open();
          actual.add((await interrupted.inspect(current!)).name);
          expect(await interrupted.reserve(current!), isNull);
          store.throwOnOpen = false;
        } else {
          actual.add('not-exercised');
        }
        current = _review(
          edition: 2,
          configuration: 'b' * 64,
          reservation: 'e' * 64,
          targetBinding: 'f' * 64,
        );
        final reopened = open();
        actual.add((await reopened.inspect(current!)).name);
        actual.add(
          await reopened.reserve(current!) == null
              ? 'refused'
              : 'unexpected-proof',
        );
        expect(actual, expected, reason: scenario);
        expect(store.compareCalls, 1);
        expect(store.image?.hold?.targetBinding, '5' * 64);
      }
    },
  );
}
