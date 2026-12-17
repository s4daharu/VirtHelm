import 'dart:async';
import 'dart:io';

import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/rejected_connection_recovery.dart';

const _draft = ApiCredentials(
  tokenId: 'reader@pve!candidate',
  secret: 'fixture',
);

class RecoveryFixture {
  RecoveryFixture({
    bool insecure = false,
    String endpoint = 'https://pve.invalid:8006',
  }) : scope = (
         profileId: 'one',
         endpoint: endpoint,
         allowInvalidCertificates: insecure,
         securityConfiguration: Object(),
         generation: 3,
         networkEpoch: 1,
         authEpoch: 2,
         foregroundEpoch: 1,
       ) {
    currentScope = scope;
    recovery = RejectedConnectionRecovery(
      scope: scope,
      currentScope: () => currentScope,
      open: (target, credentials) {
        check(target.profileId == 'one', 'exact saved identity');
        check(target.endpoint == scope.endpoint, 'exact HTTPS origin');
        check(target.allowInvalidCertificates == insecure, 'exact TLS choice');
        check(identical(credentials, _draft), 'same reviewed candidate');
        events.add('open');
        return (
          version: () async {
            events.add('version');
            final gate = versionGate;
            if (gate != null) return gate.future;
            return '9.2.0';
          },
          inventory: () async {
            events.add('inventory');
            if (readFailure case final failure?) throw failure;
          },
          close: () => events.add('close'),
        );
      },
      store: (target, credentials, permit) async {
        check(target == scope, 'unchanged vault target');
        check(identical(credentials, _draft), 'exact verified credential');
        events.add('queued');
        if (queueGate case final gate?) await gate.future;
        if (saveWithoutPermit) {
          retainedPermit = permit;
          return CredentialReplacementStoreOutcome.saved;
        }
        if (rejectOtherDraft) {
          check(
            !permit.consume(
              target,
              const ApiCredentials(tokenId: 'x@pve!x', secret: 'other'),
            ),
            'cannot substitute an unreviewed candidate',
          );
        }
        if (!permit.consume(target, credentials)) {
          return CredentialReplacementStoreOutcome.notDispatched;
        }
        events.add('dispatch');
        check(!permit.consume(target, credentials), 'permit is one-use');
        if (storeError) throw StateError('private fixture error');
        if (resultGate case final gate?) return gate.future;
        return CredentialReplacementStoreOutcome.saved;
      },
    );
  }
  final RejectedConnectionScope scope;
  late RejectedConnectionScope? currentScope;
  late final RejectedConnectionRecovery recovery;
  final events = <String>[];
  Completer<String>? versionGate;
  Completer<void>? queueGate;
  Completer<CredentialReplacementStoreOutcome>? resultGate;
  PveFailure? readFailure;
  bool storeError = false;
  bool rejectOtherDraft = false;
  bool saveWithoutPermit = false;
  CredentialReplacementPermit? retainedPermit;

  Future<ReplacementOutcome> run({bool accepts = false}) =>
      recovery.replace(_draft, acceptsSavedInsecureOrigin: accepts);

  void sequence(String expected) =>
      check(events.join(',') == expected, 'expected $expected, saw $events');
}

void check(bool value, String assertion) {
  if (!value) throw StateError(assertion);
}

Future<void> flush() => Future<void>.delayed(Duration.zero);

final recoveryCases = <String, Future<void> Function()>{
  'Only HTTP 401 is credential rejection evidence': () async {
    check(isObservedCredentialRejection(401), '401 is an auth rejection');
    for (final status in [null, 403, 404, 500]) {
      check(!isObservedCredentialRejection(status), 'only an explicit 401');
    }
  },
  'Same origin is verified by two ordered reads before one save': () async {
    final flow = RecoveryFixture();
    check(await flow.run() == ReplacementOutcome.saved, 'saved');
    flow.sequence('open,version,inventory,close,queued,dispatch');
    check(
      await flow.run() == ReplacementOutcome.expired,
      'single replacement per flow',
    );
    flow.sequence('open,version,inventory,close,queued,dispatch');
  },
  'An unverified TLS origin requires an additional explicit choice': () async {
    final flow = RecoveryFixture(insecure: true);
    check(
      await flow.run() == ReplacementOutcome.insecureOriginNotConfirmed,
      'no silent opt-in',
    );
    flow.sequence('');
    check(
      await flow.run(accepts: true) == ReplacementOutcome.saved,
      'confirmed exact origin',
    );
  },
  'A malformed saved origin never starts verification': () async {
    final flow = RecoveryFixture(endpoint: 'http://pve.invalid:8006');
    check(await flow.run() == ReplacementOutcome.expired, 'no lower-trust URL');
    flow.sequence('');
  },
  'Both token ID and secret are required before verification': () async {
    final flow = RecoveryFixture();
    final outcome = await flow.recovery.replace(
      const ApiCredentials(tokenId: 'reader@pve!candidate', secret: ''),
      acceptsSavedInsecureOrigin: false,
    );
    check(outcome == ReplacementOutcome.invalidInput, 'invalid input');
    flow.sequence('');
  },
  for (final row in [
    (401, ReplacementOutcome.rejected),
    (403, ReplacementOutcome.denied),
    (503, ReplacementOutcome.unavailable),
  ])
    'Failed inventory ${row.$1} never queues a credential write': () async {
      final flow = RecoveryFixture()
        ..readFailure = PveFailure('private fixture', status: row.$1);
      check(await flow.run() == row.$2, 'bounded failure outcome');
      flow.sequence('open,version,inventory,close');
    },
  'Cover retirement drops a late version without an inventory request':
      () async {
        final flow = RecoveryFixture()..versionGate = Completer<String>();
        final result = flow.run();
        flow.recovery.retire();
        flow.sequence('open,version,close');
        flow.versionGate!.complete('8.4.0');
        check(await result == ReplacementOutcome.expired, 'old result retired');
        flow.sequence('open,version,close');
      },
  'Returning to a profile at a newer epoch cannot revive the old check':
      () async {
        final flow = RecoveryFixture()..versionGate = Completer<String>();
        final result = flow.run();
        final s = flow.scope;
        flow.currentScope = (
          profileId: s.profileId,
          endpoint: s.endpoint,
          allowInvalidCertificates: s.allowInvalidCertificates,
          securityConfiguration: s.securityConfiguration,
          generation: s.generation + 2,
          networkEpoch: s.networkEpoch,
          authEpoch: s.authEpoch,
          foregroundEpoch: s.foregroundEpoch,
        );
        flow.versionGate!.complete('8.4.0');
        check(await result == ReplacementOutcome.expired, 'ABA retired');
        flow.sequence('open,version,close');
      },
  'A queued write cannot dispatch after the review retires': () async {
    final flow = RecoveryFixture()..queueGate = Completer<void>();
    final result = flow.run();
    await flush();
    flow.sequence('open,version,inventory,close,queued');
    flow.recovery.retire();
    flow.queueGate!.complete();
    check(
      await result == ReplacementOutcome.expired,
      'revoked before dispatch',
    );
    flow.sequence('open,version,inventory,close,queued');
  },
  'Unknown vault acknowledgement cannot start another attempt in that review':
      () async {
        final flow = RecoveryFixture()..storeError = true;
        check(
          await flow.run() == ReplacementOutcome.storageUnconfirmed,
          'unknown local write',
        );
        check(await flow.run() == ReplacementOutcome.expired, 'retired review');
        flow.sequence('open,version,inventory,close,queued,dispatch');
      },
  'A completed storage callback cannot leave behind a usable permit': () async {
    final flow = RecoveryFixture()..saveWithoutPermit = true;
    check(
      await flow.run() == ReplacementOutcome.storageUnavailable,
      'not dispatched',
    );
    check(!flow.retainedPermit!.consume(flow.scope, _draft), 'stale permit');
    flow.sequence('open,version,inventory,close,queued');
  },
  'The permit cannot authorize a different candidate': () async {
    final flow = RecoveryFixture()..rejectOtherDraft = true;
    check(
      await flow.run() == ReplacementOutcome.saved,
      'exact original candidate is saved',
    );
    flow.sequence('open,version,inventory,close,queued,dispatch');
  },
  'A pending write prevents a concurrent attempt': () async {
    final flow = RecoveryFixture()
      ..resultGate = Completer<CredentialReplacementStoreOutcome>();
    final first = flow.run();
    await flush();
    check(await flow.run() == ReplacementOutcome.checking, 'already checking');
    flow.resultGate!.complete(CredentialReplacementStoreOutcome.saved);
    check(await first == ReplacementOutcome.saved, 'acknowledged');
    flow.sequence('open,version,inventory,close,queued,dispatch');
  },
  'A successful dispatched write is not reported as undispatched after route loss':
      () async {
        final flow = RecoveryFixture()
          ..resultGate = Completer<CredentialReplacementStoreOutcome>();
        final first = flow.run();
        await flush();
        flow.recovery.retire();
        flow.resultGate!.complete(CredentialReplacementStoreOutcome.saved);
        check(
          await first == ReplacementOutcome.saved,
          'acknowledgement stays true',
        );
        check(flow.recovery.retired, 'the UI must not revive');
        flow.sequence('open,version,inventory,close,queued,dispatch');
      },
  'An uncertain dispatched write stays uncertain after route loss': () async {
    final flow = RecoveryFixture()
      ..resultGate = Completer<CredentialReplacementStoreOutcome>();
    final first = flow.run();
    await flush();
    flow.recovery.retire();
    flow.resultGate!.complete(CredentialReplacementStoreOutcome.unconfirmed);
    check(
      await first == ReplacementOutcome.storageUnconfirmed,
      'still unknown',
    );
    check(flow.recovery.retired, 'the UI must not revive');
    flow.sequence('open,version,inventory,close,queued,dispatch');
  },
};

Future<void> main() async {
  var failures = 0;
  for (final entry in recoveryCases.entries) {
    try {
      await entry.value();
      stdout.writeln('PASS: ${entry.key}');
    } catch (error) {
      failures++;
      stdout.writeln('FAIL: ${entry.key}: $error');
    }
  }
  if (failures != 0) throw StateError('$failures recovery fixture failures');
}
