import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/restore_interlock.dart';

typedef _SyncInertAttempt =
    Future<RestoreInterlockResult> Function(
      RestoreInterlockConfirmation, {
      required RestoreInterlockInertMark Function() noteInertBoundary,
    });
typedef _AsyncInertAttempt =
    Future<RestoreInterlockResult> Function(
      RestoreInterlockConfirmation, {
      required Future<RestoreInterlockInertMark> Function() noteInertBoundary,
    });

final _domain = 'a' * 64;
final _key = List<int>.filled(32, 7);
final _plan = (sourceVmid: 100, targetVmid: 901, fingerprint: 'b' * 64);
final _scope = (clusterToken: 'c' * 64, sessionToken: 'd' * 64);

String _hex(String ch) => ch * 64;
String _sha(String image) => sha256.convert(utf8.encode(image)).toString();

String _image(int revision, List<String> claims, {int version = 1}) {
  final marker = Hmac(sha256, _key)
      .convert(utf8.encode('virthelm-restore-interlock-v1/keycheck\n$_domain'))
      .toString();
  return jsonEncode([version, _domain, revision, marker, claims]);
}

enum _Cut {
  none,
  notCommitted,
  uncertainBeforePublish,
  lostAcknowledgement,
  falseAcknowledgement,
  lostPrimaryAfterAcknowledgement,
  throwBeforePublish,
}

final class _Anchor implements RestoreInterlockAnchor {
  _Anchor(this.point);

  RestoreInterlockCheckpoint point;
  bool accessible = true;

  @override
  Future<RestoreInterlockCheckpoint?> readTrustedCheckpoint() async =>
      accessible ? point : null;
}

final class _Storage implements RestoreInterlockStore {
  _Storage()
    : primary = _image(0, []),
      anchor = _Anchor((
        domain: _domain,
        revision: 0,
        sha256: _sha(_image(0, [])),
      ));

  String? primary;
  final _Anchor anchor;
  _Cut cut = _Cut.none;
  int commitCalls = 0;
  Future<void> Function()? beforeCompare;
  void Function()? afterAcknowledgement;
  void Function()? onReadImage;

  void putAnchoredImage(String image, int revision) {
    primary = image;
    anchor.point = (domain: _domain, revision: revision, sha256: _sha(image));
  }

  @override
  Future<String?> readImage() async {
    onReadImage?.call();
    return primary;
  }

  @override
  Future<RestoreInterlockCommit> compareAndCommit({
    required RestoreInterlockCheckpoint expected,
    required RestoreInterlockCheckpoint next,
    required String image,
  }) async {
    commitCalls++;
    await beforeCompare?.call();
    final current = primary;
    if (!anchor.accessible ||
        current == null ||
        anchor.point != expected ||
        _sha(current) != expected.sha256 ||
        next.domain != expected.domain ||
        next.revision != expected.revision + 1 ||
        _sha(image) != next.sha256) {
      return RestoreInterlockCommit.rejected;
    }
    switch (cut) {
      case _Cut.notCommitted:
        return RestoreInterlockCommit.rejected;
      case _Cut.uncertainBeforePublish:
        anchor.accessible = false;
        return RestoreInterlockCommit.unknown;
      case _Cut.throwBeforePublish:
        anchor.accessible = false;
        throw StateError('simulated interruption');
      case _Cut.falseAcknowledgement:
        return RestoreInterlockCommit.durable;
      case _Cut.none:
      case _Cut.lostAcknowledgement:
      case _Cut.lostPrimaryAfterAcknowledgement:
        primary = image;
        anchor.point = next;
    }
    if (cut == _Cut.lostAcknowledgement) return RestoreInterlockCommit.unknown;
    if (cut == _Cut.lostPrimaryAfterAcknowledgement) primary = null;
    afterAcknowledgement?.call();
    return RestoreInterlockCommit.durable;
  }
}

final class _Scenario {
  _Scenario({_Storage? backing, String? domain, List<int>? key})
    : store = backing ?? _Storage() {
    interlock = RestoreInterlock(
      domain: domain ?? _domain,
      key: key ?? _key,
      anchor: store.anchor,
      store: store,
      currentScope: () => scope,
      elapsed: () => readElapsed?.call() ?? elapsed,
      readFreshObservation: (plan) async {
        freshReads++;
        final reader = fresh;
        return reader == null
            ? observation(plan: plan, binding: scope, index: ++nextIndex)
            : await reader(plan);
      },
    );
  }

  final _Storage store;
  late final RestoreInterlock interlock;
  RestoreInterlockScope? scope = _scope;
  Duration elapsed = const Duration(seconds: 1);
  Duration Function()? readElapsed;
  int nextIndex = 10;
  int freshReads = 0;
  int boundaryCalls = 0;
  FutureOr<RestoreInterlockObservation?> Function(RestoreInterlockPlan)? fresh;

  RestoreInterlockObservation observation({
    RestoreInterlockPlan? plan,
    RestoreInterlockScope? binding,
    int index = 10,
    bool ready = true,
  }) => (
    plan: plan ?? _plan,
    scope: binding ?? _scope,
    sequence: index,
    ready: ready,
  );

  RestoreInterlockConfirmation? confirm({
    RestoreInterlockPlan? plan,
    RestoreInterlockScope? binding,
    String? typed,
  }) {
    final review = observation(plan: plan, binding: binding);
    return interlock.confirm(
      review,
      typedVmid: typed ?? '${review.plan.targetVmid}',
    );
  }

  Future<RestoreInterlockResult> attempt(
    RestoreInterlockConfirmation confirmation, {
    RestoreInterlockInertMark Function()? boundary,
  }) {
    RestoreInterlockInertMark note() {
      boundaryCalls++;
      return boundary?.call() ?? RestoreInterlockInertMark.noted;
    }

    return interlock.attempt(confirmation, noteInertBoundary: note);
  }
}

void main() {
  test('the actual inert boundary rejects an asynchronous marker callback', () {
    final attempt = _Scenario().interlock.attempt;
    expect(attempt, isA<_SyncInertAttempt>());
    expect(attempt, isNot(isA<_AsyncInertAttempt>()));
  });

  test(
    'boundary waits for the atomic reservation and independent read-back',
    () async {
      final s = _Scenario();
      final enteringCommit = Completer<bool>();
      final releaseCommit = Completer<void>();
      s.store.beforeCompare = () {
        enteringCommit.complete(true);
        return releaseCommit.future;
      };
      final attempt = s.attempt(
        s.confirm()!,
        boundary: () {
          expect(s.store.anchor.point.revision, 1);
          return RestoreInterlockInertMark.noted;
        },
      );
      try {
        expect(
          await Future.any([enteringCommit.future, attempt.then((_) => false)]),
          isTrue,
        );
        expect(s.boundaryCalls, 0);
        expect(s.store.anchor.point.revision, 0);
      } finally {
        releaseCommit.complete();
      }

      expect(await attempt, RestoreInterlockResult.inertBoundaryInvoked);
      expect(s.store.anchor.point.revision, 1);
      expect(s.store.anchor.point.sha256, _sha(s.store.primary!));
      expect(s.store.primary, isNot(contains(_scope.clusterToken)));
      expect(s.store.primary, isNot(contains(_scope.sessionToken)));
      expect(s.store.primary, isNot(contains(_plan.fingerprint)));
      expect(s.freshReads, 2);
      expect(s.boundaryCalls, 1);
    },
  );

  test('a wrong or non-alternate typed VMID cannot create confirmation', () {
    final s = _Scenario();
    for (final typed in ['0901', '901 ', ' 901', '100']) {
      expect(s.confirm(typed: typed), isNull);
    }
    expect(
      s.confirm(
        plan: (sourceVmid: 901, targetVmid: 901, fingerprint: _hex('f')),
      ),
      isNull,
    );
    expect(
      s.confirm(
        plan: (sourceVmid: 100, targetVmid: 901, fingerprint: 'raw name'),
      ),
      isNull,
    );
    s.scope = null;
    expect(s.confirm(), isNull);
  });

  test('only the same owner and one attempt can use a confirmation', () async {
    final s = _Scenario();
    final foreign = _Scenario(backing: s.store);
    final confirmation = s.confirm()!;
    expect(await foreign.attempt(confirmation), RestoreInterlockResult.denied);
    expect(foreign.boundaryCalls, 0);
    final first = s.attempt(confirmation);
    final duplicate = s.attempt(confirmation);
    expect(await duplicate, RestoreInterlockResult.denied);
    expect(await first, RestoreInterlockResult.inertBoundaryInvoked);
    expect(s.store.commitCalls, 1);
    expect(s.boundaryCalls, 1);
  });

  test(
    'two preconfirmed owners racing for one cluster VMID invoke once',
    () async {
      final s = _Scenario();
      final other = _Scenario(backing: s.store);
      other.scope = (
        clusterToken: _scope.clusterToken,
        sessionToken: _hex('f'),
      );
      final differentPlan = (
        sourceVmid: 101,
        targetVmid: 901,
        fingerprint: _hex('e'),
      );
      final bothComparing = Completer<bool>();
      final release = Completer<void>();
      s.store.beforeCompare = () {
        if (s.store.commitCalls == 2) bothComparing.complete(true);
        return release.future;
      };
      final first = s.attempt(s.confirm()!);
      final second = other.attempt(
        other.confirm(plan: differentPlan, binding: other.scope)!,
      );
      final results = Future.wait([first, second]);
      try {
        expect(
          await Future.any([
            bothComparing.future,
            first.then((_) => false),
            second.then((_) => false),
          ]),
          isTrue,
        );
        expect(s.boundaryCalls + other.boundaryCalls, 0);
      } finally {
        release.complete();
      }
      expect(
        await results,
        unorderedEquals([
          RestoreInterlockResult.inertBoundaryInvoked,
          RestoreInterlockResult.commitUnacknowledged,
        ]),
      );
      expect(s.boundaryCalls + other.boundaryCalls, 1);
      expect(s.store.anchor.point.revision, 1);
    },
  );

  test(
    'restart and reconnect keep a reservation but another cluster can use the VMID',
    () async {
      final s = _Scenario();
      expect(
        await s.attempt(s.confirm()!),
        RestoreInterlockResult.inertBoundaryInvoked,
      );
      s.interlock.close();
      final reopened = _Scenario(backing: s.store);
      reopened.scope = (
        clusterToken: _scope.clusterToken,
        sessionToken: _hex('f'),
      );
      expect(
        await reopened.attempt(reopened.confirm(binding: reopened.scope)!),
        RestoreInterlockResult.targetAlreadyHeld,
      );
      expect(reopened.boundaryCalls, 0);

      reopened.scope = (clusterToken: _hex('e'), sessionToken: _hex('f'));
      expect(
        await reopened.attempt(reopened.confirm(binding: reopened.scope)!),
        RestoreInterlockResult.inertBoundaryInvoked,
      );
      expect(reopened.store.anchor.point.revision, 2);
    },
  );

  for (final cut in [
    _Cut.notCommitted,
    _Cut.uncertainBeforePublish,
    _Cut.lostAcknowledgement,
    _Cut.throwBeforePublish,
  ]) {
    test(
      'a $cut commitment cannot dispatch or be retried with its confirmation',
      () async {
        final s = _Scenario()..store.cut = cut;
        final confirmation = s.confirm()!;
        expect(
          await s.attempt(confirmation),
          RestoreInterlockResult.commitUnacknowledged,
        );
        expect(s.boundaryCalls, 0);
        expect(await s.attempt(confirmation), RestoreInterlockResult.denied);
        expect(s.store.commitCalls, 1);

        if (cut != _Cut.notCommitted) {
          expect(s.confirm(), isNull);
          final reopened = _Scenario(backing: s.store);
          expect(
            await reopened.attempt(reopened.confirm()!),
            cut == _Cut.lostAcknowledgement
                ? RestoreInterlockResult.targetAlreadyHeld
                : RestoreInterlockResult.storageUnavailable,
          );
          expect(reopened.boundaryCalls, 0);
        }
      },
    );
  }

  for (final cut in [
    _Cut.falseAcknowledgement,
    _Cut.lostPrimaryAfterAcknowledgement,
  ]) {
    test('claimed $cut cannot replace matching anchored read-back', () async {
      final s = _Scenario()..store.cut = cut;
      expect(
        await s.attempt(s.confirm()!),
        RestoreInterlockResult.heldWithoutDispatch,
      );
      expect(s.boundaryCalls, 0);
      expect(s.confirm(), isNull);
    });
  }

  test('an exception at the inert boundary leaves the durable hold', () async {
    final s = _Scenario();
    expect(
      await s.attempt(
        s.confirm()!,
        boundary: () => throw StateError('synthetic'),
      ),
      RestoreInterlockResult.inertBoundaryThrew,
    );
    expect(s.boundaryCalls, 1);
    final reopened = _Scenario(backing: s.store);
    expect(
      await reopened.attempt(reopened.confirm()!),
      RestoreInterlockResult.targetAlreadyHeld,
    );
    expect(reopened.boundaryCalls, 0);
  });

  for (final which in [
    'wrong-cluster',
    'wrong-session',
    'wrong-source',
    'wrong-target',
    'wrong-plan',
    'stale',
    'ambiguous',
    'not-ready',
  ]) {
    test('the independent precommit reader rejects $which evidence', () async {
      final s = _Scenario();
      s.fresh = (plan) => switch (which) {
        'wrong-cluster' => s.observation(
          binding: (clusterToken: _hex('e'), sessionToken: _scope.sessionToken),
          index: 11,
        ),
        'wrong-session' => s.observation(
          binding: (clusterToken: _scope.clusterToken, sessionToken: _hex('e')),
          index: 11,
        ),
        'wrong-source' => s.observation(
          plan: (
            sourceVmid: 101,
            targetVmid: 901,
            fingerprint: _plan.fingerprint,
          ),
          index: 11,
        ),
        'wrong-target' => s.observation(
          plan: (
            sourceVmid: 100,
            targetVmid: 902,
            fingerprint: _plan.fingerprint,
          ),
          index: 11,
        ),
        'wrong-plan' => s.observation(
          plan: (sourceVmid: 100, targetVmid: 901, fingerprint: _hex('e')),
          index: 11,
        ),
        'stale' => s.observation(index: 10),
        'ambiguous' => null,
        'not-ready' => s.observation(index: 11, ready: false),
        _ => throw StateError('unknown case'),
      };
      expect(await s.attempt(s.confirm()!), RestoreInterlockResult.denied);
      expect(s.store.commitCalls, 0);
      expect(s.boundaryCalls, 0);
    });
  }

  test(
    'stale post-acknowledgement evidence prevents dispatch but keeps the hold',
    () async {
      final s = _Scenario();
      s.fresh = (plan) => s.observation(index: 11);
      expect(
        await s.attempt(s.confirm()!),
        RestoreInterlockResult.heldWithoutDispatch,
      );
      expect(s.freshReads, 2);
      expect(s.boundaryCalls, 0);
      final reopened = _Scenario(backing: s.store);
      expect(
        await reopened.attempt(reopened.confirm()!),
        RestoreInterlockResult.targetAlreadyHeld,
      );
    },
  );

  for (final reason in [
    'session replaced',
    'coordinator closed',
    'deadline',
    'clock regressed',
  ]) {
    test('$reason during persistence prevents the inert boundary', () async {
      final s = _Scenario();
      s.store.afterAcknowledgement = () {
        switch (reason) {
          case 'session replaced':
            s.scope = (
              clusterToken: _scope.clusterToken,
              sessionToken: _hex('e'),
            );
          case 'coordinator closed':
            s.interlock.close();
          case 'deadline':
            s.elapsed += RestoreInterlock.reviewWindow;
          case 'clock regressed':
            s.elapsed = Duration.zero;
          default:
            throw StateError('unknown case');
        }
      };
      expect(
        await s.attempt(s.confirm()!),
        RestoreInterlockResult.heldWithoutDispatch,
      );
      expect(s.boundaryCalls, 0);
      expect(s.store.anchor.point.revision, 1);
    });
  }

  test('final scope sample comes after the last clock callback', () async {
    final s = _Scenario();
    s.store.onReadImage = () {
      if (s.freshReads == 2) {
        s.readElapsed = () {
          s.scope = (
            clusterToken: _scope.clusterToken,
            sessionToken: _hex('e'),
          );
          return s.elapsed;
        };
      }
    };
    expect(
      await s.attempt(s.confirm()!),
      RestoreInterlockResult.heldWithoutDispatch,
    );
    expect(s.boundaryCalls, 0);
    expect(s.store.anchor.point.revision, 1);
  });

  test(
    'losing independent anchor during postcommit evidence prevents dispatch',
    () async {
      final s = _Scenario();
      s.fresh = (plan) {
        if (s.freshReads == 2) s.store.anchor.accessible = false;
        return s.observation(index: 10 + s.freshReads);
      };
      expect(
        await s.attempt(s.confirm()!),
        RestoreInterlockResult.heldWithoutDispatch,
      );
      expect(s.boundaryCalls, 0);
    },
  );

  for (final corruption in [
    'missing-image',
    'missing-authority',
    'wrong-key',
    'wrong-domain',
    'digest-mismatch',
    'unsupported-schema',
    'duplicate-record',
    'revision-mismatch',
    'noncanonical',
    'oversized',
  ]) {
    test(
      'untrusted $corruption storage is never repaired or treated as empty',
      () async {
        final store = _Storage();
        switch (corruption) {
          case 'missing-image':
            store.primary = null;
          case 'missing-authority':
            store.anchor.accessible = false;
          case 'digest-mismatch':
            store.primary = _image(1, [_hex('b')]);
          case 'unsupported-schema':
            store.putAnchoredImage(_image(0, [], version: 2), 0);
          case 'duplicate-record':
            store.putAnchoredImage(_image(2, [_hex('b'), _hex('b')]), 2);
          case 'revision-mismatch':
            store.putAnchoredImage(_image(0, []), 1);
          case 'noncanonical':
            store.putAnchoredImage(' ${_image(0, [])}', 0);
          case 'oversized':
            store.putAnchoredImage('x' * 8192, 0);
        }
        final s = _Scenario(
          backing: store,
          key: corruption == 'wrong-key' ? List.filled(32, 6) : null,
          domain: corruption == 'wrong-domain' ? _hex('e') : null,
        );
        expect(
          await s.attempt(s.confirm()!),
          RestoreInterlockResult.storageUnavailable,
        );
        expect(s.store.commitCalls, 0);
        expect(s.boundaryCalls, 0);
      },
    );
  }

  test(
    'restoring an authentic older primary does not roll back its authority',
    () async {
      final s = _Scenario();
      final oldPrimary = s.store.primary;
      expect(
        await s.attempt(s.confirm()!),
        RestoreInterlockResult.inertBoundaryInvoked,
      );
      s.store.primary = oldPrimary;
      final reopened = _Scenario(backing: s.store);
      expect(
        await reopened.attempt(reopened.confirm()!),
        RestoreInterlockResult.storageUnavailable,
      );
      expect(reopened.boundaryCalls, 0);
      expect(reopened.store.commitCalls, 1);
    },
  );

  test('a full anchored ledger never evicts a claim', () async {
    final s = _Scenario();
    final claims = List.generate(
      32,
      (i) => i.toRadixString(16).padLeft(64, '0'),
    );
    final full = _image(32, claims);
    s.store.putAnchoredImage(full, 32);
    expect(
      await s.attempt(s.confirm()!),
      RestoreInterlockResult.capacityExhausted,
    );
    expect(s.store.primary, full);
    expect(s.store.commitCalls, 0);
    expect(s.boundaryCalls, 0);
  });
}
