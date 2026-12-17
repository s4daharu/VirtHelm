import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/rejected_connection_recovery.dart';

const _a = ConnectionProfile(
  id: 'a',
  name: 'A',
  endpoint: 'https://a.invalid:8006',
);
const _b = ConnectionProfile(
  id: 'b',
  name: 'B',
  endpoint: 'https://b.invalid:443',
);
const _c = ConnectionProfile(
  id: 'c',
  name: 'C',
  endpoint: 'https://c.invalid:8006',
);
const _old = ApiCredentials(tokenId: 'reader@pve!old', secret: 'prior-a');
const _other = ApiCredentials(tokenId: 'reader@pve!other', secret: 'prior-b');
const _next = ApiCredentials(
  tokenId: 'reader@pve!replacement',
  secret: 'proposed-a',
);

class _Vault implements CredentialVault {
  final contents = <String, ApiCredentials>{};
  final calls = <String>[];
  Completer<void>? pauseC;
  bool throwAfter = false;
  bool throwBefore = false;
  bool readFails = false;

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    calls.add('read:$id');
    if (readFails && id == 'a') throw StateError('fixture vault read failed');
    return contents[id];
  }

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    calls.add('store:$id');
    if (id == 'c') {
      if (pauseC case final gate?) await gate.future;
    }
    if (id == 'a' && throwBefore) {
      throw StateError('fixture write failed before save');
    }
    contents[id] = credentials;
    if (id == 'a' && throwAfter) {
      throw StateError('fixture write failed after save');
    }
  }

  @override
  Future<void> remove(String id) async {
    calls.add('remove:$id');
    contents.remove(id);
  }
}

class _Fixture {
  _Fixture(this.repo, this.prefs, this.vault);
  final ProfileRepository repo;
  final SharedPreferences prefs;
  final _Vault vault;

  RejectedConnectionScope scope({
    String profileId = 'a',
    String endpoint = 'https://a.invalid:8006',
    bool allowInvalidCertificates = false,
  }) => (
    profileId: profileId,
    endpoint: endpoint,
    allowInvalidCertificates: allowInvalidCertificates,
    securityConfiguration: repo.offlineCacheScope(profileId),
    generation: 1,
    networkEpoch: 1,
    authEpoch: 2,
    foregroundEpoch: 3,
  );

  RejectedConnectionRecovery flow(
    RejectedConnectionScope reviewed, {
    void Function()? onQueued,
  }) => RejectedConnectionRecovery(
    scope: reviewed,
    currentScope: () => reviewed,
    open: (_, _) =>
        (version: () async => '8.4.0', inventory: () async {}, close: () {}),
    store: (target, candidate, permit) {
      onQueued?.call();
      return repo.replaceRejectedCredential(target, candidate, permit);
    },
  );

  Map<String, Object?> settings() => {
    for (final key in prefs.getKeys()) key: prefs.get(key),
  };

  Future<ReplacementOutcome> replace([RejectedConnectionScope? reviewed]) =>
      flow(
        reviewed ?? scope(),
      ).replace(_next, acceptsSavedInsecureOrigin: true);
}

Future<_Fixture> _fixture() async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  final vault = _Vault();
  final repo = ProfileRepository(prefs, vault);
  await repo.save(_a, _old);
  await repo.save(_b, _other);
  await repo.setActive(_a.id);
  vault.calls.clear();
  return _Fixture(repo, prefs, vault);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Replacing one token changes only its vault slot and security identity',
    () async {
      final f = await _fixture();
      final oldA = f.repo.offlineCacheScope('a');
      final oldB = f.repo.offlineCacheScope('b');
      final oldPrefs = f.settings();
      expect(await f.replace(), ReplacementOutcome.saved);
      expect(f.vault.calls, ['store:a']);
      expect(f.vault.contents, {'a': _next, 'b': _other});
      expect(f.settings(), oldPrefs);
      expect(f.repo.activeId, 'a');
      expect(identical(f.repo.offlineCacheScope('a'), oldA), isFalse);
      expect(identical(f.repo.offlineCacheScope('b'), oldB), isTrue);
    },
  );

  test(
    'A queued credential write cannot execute after review retirement',
    () async {
      final f = await _fixture();
      f.vault.pauseC = Completer<void>();
      final unrelated = f.repo.save(_c, _other);
      final queued = Completer<void>();
      final flow = f.flow(f.scope(), onQueued: queued.complete);
      final replacement = flow.replace(
        _next,
        acceptsSavedInsecureOrigin: false,
      );
      await queued.future;
      flow.retire();
      f.vault.pauseC!.complete();
      await unrelated;
      expect(await replacement, ReplacementOutcome.expired);
      expect(f.vault.calls.where((event) => event.endsWith(':a')), isEmpty);
      expect(f.vault.contents['a'], _old);
    },
  );

  test(
    'A stale security-configuration marker never reaches the vault',
    () async {
      final f = await _fixture();
      final reviewed = f.scope();
      await f.repo.updateConfigurationMetadata(_a);
      f.vault.calls.clear();
      expect(await f.replace(reviewed), ReplacementOutcome.storageUnavailable);
      expect(f.vault.calls, isEmpty);
    },
  );

  test(
    'A different saved endpoint or trust policy cannot be overwritten',
    () async {
      final f = await _fixture();
      expect(
        await f.replace(f.scope(endpoint: _b.endpoint)),
        ReplacementOutcome.storageUnavailable,
      );
      expect(
        await f.replace(f.scope(allowInvalidCertificates: true)),
        ReplacementOutcome.storageUnavailable,
      );
      expect(f.vault.calls, isEmpty);
    },
  );

  test(
    'An uncleared access-scoped cache blocks a vault change without writing preferences',
    () async {
      final f = await _fixture();
      await f.prefs.setString('offline_counts_v1:a', 'old observation');
      await f.prefs.setString('offline_inventory_v1:b', 'other observation');
      final old = f.settings();
      expect(await f.replace(), ReplacementOutcome.storageUnavailable);
      expect(f.vault.calls, isEmpty);
      expect(f.settings(), old);
    },
  );

  test(
    'Lost acknowledgement can confirm the exact saved token by one read-back',
    () async {
      final f = await _fixture();
      f.vault.throwAfter = true;
      expect(await f.replace(), ReplacementOutcome.saved);
      expect(f.vault.calls, ['store:a', 'read:a']);
      expect(f.vault.contents['a'], _next);
      expect(f.repo.hasUnconfirmedCredentialReplacement('a'), isFalse);
    },
  );

  test(
    'Read-back of a different credential reports the replacement was not saved',
    () async {
      final f = await _fixture();
      f.vault.throwBefore = true;
      expect(await f.replace(), ReplacementOutcome.storageNotSaved);
      expect(f.vault.calls, ['store:a', 'read:a']);
      expect(f.vault.contents['a'], _old);
      expect(f.repo.hasUnconfirmedCredentialReplacement('a'), isFalse);
    },
  );

  test(
    'Unknown result blocks reopening until a separate local slot inspection succeeds',
    () async {
      final f = await _fixture();
      f.vault.throwAfter = true;
      f.vault.readFails = true;
      final stale = f.scope();
      expect(await f.replace(stale), ReplacementOutcome.storageUnconfirmed);
      expect(f.repo.hasUnconfirmedCredentialReplacement('a'), isTrue);
      expect(f.repo.hasUnconfirmedCredentialReplacement('b'), isFalse);
      final current = f.scope();
      expect(await f.replace(current), ReplacementOutcome.storageUnavailable);
      expect(
        await f.repo.inspectReplacementCredentialSlot(stale),
        CredentialSlotObservation.stale,
      );
      expect(
        await f.repo.inspectReplacementCredentialSlot(current),
        CredentialSlotObservation.unavailable,
      );
      expect(f.vault.calls, ['store:a', 'read:a', 'read:a']);
      expect(f.repo.hasUnconfirmedCredentialReplacement('a'), isTrue);
      f.vault.readFails = false;
      expect(
        await f.repo.inspectReplacementCredentialSlot(current),
        CredentialSlotObservation.present,
      );
      expect(f.repo.hasUnconfirmedCredentialReplacement('a'), isFalse);
      expect(f.vault.calls, ['store:a', 'read:a', 'read:a', 'read:a']);
    },
  );

  test(
    'Unconfirmed slot blocks raw repository edit and delete for only that profile',
    () async {
      final f = await _fixture();
      f.vault.throwAfter = true;
      f.vault.readFails = true;
      expect(await f.replace(), ReplacementOutcome.storageUnconfirmed);
      f.vault.calls.clear();
      await expectLater(f.repo.update(_a, _old), throwsStateError);
      await expectLater(
        f.repo.updateConfigurationMetadata(_a),
        throwsStateError,
      );
      await expectLater(f.repo.delete('a'), throwsStateError);
      expect(f.vault.calls, isEmpty);
      await f.repo.update(_b, _other);
      expect(f.vault.calls, ['read:b', 'store:b']);
      expect(f.vault.contents['a'], _next);
    },
  );

  test(
    'Only a successful local slot read can say the saved token is missing',
    () async {
      final f = await _fixture();
      f.vault.contents.remove('a');
      f.vault.readFails = true;
      expect(
        await f.repo.inspectReplacementCredentialSlot(f.scope()),
        CredentialSlotObservation.unavailable,
      );
      f.vault.readFails = false;
      expect(
        await f.repo.inspectReplacementCredentialSlot(f.scope()),
        CredentialSlotObservation.missing,
      );
      expect(f.vault.calls, ['read:a', 'read:a']);
    },
  );
}
