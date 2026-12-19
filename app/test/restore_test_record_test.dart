import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/connection_site_groups.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/restore_test_record.dart';

class _Vault implements CredentialVault {
  int writes = 0;
  final values = <String, ApiCredentials>{};
  bool failNextReplacement = false;
  bool failRollback = false;
  void Function()? onReplacement;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    writes++;
    if (credentials.secret == _credentials.secret && failRollback) {
      throw StateError('Could not roll back credentials.');
    }
    values[id] = credentials;
    if (credentials.secret != _credentials.secret) onReplacement?.call();
    if (credentials.secret != _credentials.secret && failNextReplacement) {
      failNextReplacement = false;
      throw StateError('Lost acknowledgement for replacement credentials.');
    }
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async => values[id];

  @override
  Future<void> remove(String id) async => values.remove(id);
}

const _replacement = ApiCredentials(
  tokenId: 'other@pve!test',
  secret: 'replacement',
);
const _moved = ConnectionProfile(
  id: 'a',
  name: 'Test',
  endpoint: 'https://other.example:8006',
);

class _ProfileWriteFault implements SharedPreferences {
  _ProfileWriteFault(this.delegate);
  final SharedPreferences delegate;
  int rejectedProfileWrites = 0;
  bool rejectReportErasure = false;
  int rejectedReportWrites = 0;

  @override
  Object? get(String key) => delegate.get(key);

  @override
  bool containsKey(String key) => delegate.containsKey(key);

  @override
  Future<bool> setString(String key, String value) async {
    // Model an ambiguous acknowledgment and the platform's optimistic cache.
    await delegate.setString(key, value);
    if (key == 'profile_metadata_v1' && rejectedProfileWrites > 0) {
      rejectedProfileWrites--;
      return false;
    }
    if (key == 'restore_tests_v1:a' && rejectedReportWrites > 0) {
      rejectedReportWrites--;
      return false;
    }
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    if (key == 'restore_tests_v1:a' && rejectReportErasure) return false;
    return delegate.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _credentials = ApiCredentials(
  tokenId: 'test@pve!phone',
  secret: 'secret',
);
const _profile = ConnectionProfile(
  id: 'a',
  name: 'Test',
  endpoint: 'https://server.example:8006',
);
const _other = ConnectionProfile(
  id: 'b',
  name: 'Other',
  endpoint: 'https://server.example:8006',
);

GuestBackupArchive _archive({
  int index = 0,
  String node = 'test-node',
  String kind = 'qemu',
  int vmid = 101,
  String store = 'test-store',
  int size = 12345,
  int hour = 9,
}) => GuestBackupArchive(
  node: node,
  kind: kind,
  vmid: vmid,
  storage: store,
  volid: '$store:backup/vzdump-$kind-$vmid-example-$index.vma.zst',
  createdAt: DateTime.utc(2024, 2, 28, hour),
  sizeBytes: size,
);

const _report = (day: '2024-02-29', outcome: RestoreTestOutcome.restored);
const _correction = (day: '2024-03-01', outcome: RestoreTestOutcome.appFailed);

class _RejectedWrite implements SharedPreferences {
  _RejectedWrite(this.prefs);
  final SharedPreferences prefs;

  @override
  Object? get(String key) => prefs.get(key);

  @override
  Future<bool> setString(String key, String value) async {
    // The legacy plugin updates its cache before the platform acknowledges it.
    await prefs.setString(key, value);
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late _Vault vault;
  late ProfileRepository repository;
  final archive = _archive();
  const key = 'restore_tests_v1:a';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    vault = _Vault();
    repository = ProfileRepository(prefs, vault);
    await repository.save(_profile, _credentials);
  });

  test(
    'failed replacement token restores reports in process, not on restart',
    () async {
      await repository.saveRestoreTest(_profile, archive, _report);
      vault.failNextReplacement = true;
      await expectLater(
        repository.update(_profile, _replacement),
        throwsStateError,
      );
      expect((await vault.retrieve(_profile.id))?.secret, _credentials.secret);
      expect(repository.readRestoreTests(_profile, [archive]), {
        archive: _report,
      });
      expect(
        ProfileRepository(prefs, vault).readRestoreTests(_profile, [archive]),
        isEmpty,
      );
      expect(prefs.getString(key), contains(_report.day));
    },
  );

  for (final tokenChange in [false, true]) {
    test(
      'failed endpoint metadata replacement restores reports after rollback (tokenChange=$tokenChange)',
      () async {
        await repository.saveRestoreTest(_profile, archive, _report);
        final fault = _ProfileWriteFault(prefs)..rejectedProfileWrites = 1;
        final held = ProfileRepository(fault, vault);
        final action = tokenChange
            ? held.update(_moved, _replacement)
            : held.updateConfigurationMetadata(_moved);
        await expectLater(action, throwsStateError);
        expect(held.readProfiles().single.endpoint, _profile.endpoint);
        expect(held.readRestoreTests(_profile, [archive]), {archive: _report});
        expect(held.readRestoreTests(_moved, [archive]), isEmpty);
        expect(
          ProfileRepository(prefs, vault).readRestoreTests(_profile, [archive]),
          tokenChange ? isEmpty : {archive: _report},
        );
        expect(vault.writes, tokenChange ? 3 : 1);
      },
    );
  }

  Future<void> assignSite(ConnectionProfile target, String label) async {
    expect(
      await repository.changeSiteGroup(
        target,
        label,
        expectedConfiguration: repository.offlineCacheScope(target.id),
        expectedRevision: repository.siteGroupRevision,
        authorize: () => true,
      ),
      SiteGroupChange.saved,
    );
  }

  for (final (tokenChange, restoreCredentials, rejections) in [
    (false, true, 1),
    (true, true, 1),
    (true, false, 1),
    (false, true, 2),
  ]) {
    test(
      'identity rollback preserves only confirmed site annotations '
      '(token=$tokenChange, rollback=$restoreCredentials, rejections=$rejections)',
      () async {
        await repository.save(_other, _credentials);
        await assignSite(_profile, 'Original');
        await assignSite(_other, 'Other site');
        final fault = _ProfileWriteFault(prefs)
          ..rejectedProfileWrites = rejections;
        vault.failRollback = !restoreCredentials;
        final held = ProfileRepository(fault, vault);
        final action = tokenChange
            ? held.update(_profile, _replacement)
            : held.updateConfigurationMetadata(_moved);
        await expectLater(action, throwsStateError);
        final confirmed = restoreCredentials && rejections == 1;
        expect(
          held.connectionSites.groupOf(_profile),
          confirmed ? 'Original' : null,
        );
        expect(held.connectionSites.groupOf(_moved), isNull);
        if (rejections == 1) {
          await prefs.reload();
          expect(held.connectionSites.groupOf(_other), 'Other site');
          final cold = ProfileRepository(prefs, vault);
          expect(
            cold.connectionSites.groupOf(_profile),
            confirmed ? 'Original' : null,
          );
          expect(cold.connectionSites.groupOf(_other), 'Other site');
        }
      },
    );
  }

  test(
    'failed token rollback retains reports on disk but never exposes them',
    () async {
      await repository.saveRestoreTest(_profile, archive, _report);
      vault.failNextReplacement = true;
      vault.failRollback = true;
      await expectLater(
        repository.update(_profile, _replacement),
        throwsStateError,
      );
      expect((await vault.retrieve(_profile.id))?.secret, _replacement.secret);
      expect(prefs.getString(key), contains(_report.day));
      expect(repository.readRestoreTests(_profile, [archive]), isEmpty);
      final reopened = ProfileRepository(prefs, vault);
      expect(reopened.readRestoreTests(_profile, [archive]), isEmpty);
      await reopened.saveRestoreTest(_profile, archive, _correction);
      expect(reopened.readRestoreTests(_profile, [archive]), {
        archive: _correction,
      });
    },
  );

  test(
    'an unacknowledged metadata rollback never exposes quarantined reports',
    () async {
      await repository.saveRestoreTest(_profile, archive, _report);
      final fault = _ProfileWriteFault(prefs)..rejectedProfileWrites = 2;
      final held = ProfileRepository(fault, vault);
      await expectLater(
        held.updateConfigurationMetadata(_moved),
        throwsStateError,
      );
      expect(prefs.getString(key), contains(_report.day));
      expect(held.readRestoreTests(_profile, [archive]), isEmpty);
      expect(held.readRestoreTests(_moved, [archive]), isEmpty);
      expect(vault.writes, 1);
    },
  );

  test(
    'successful token replacement stays committed if report erasure fails',
    () async {
      await repository.saveRestoreTest(_profile, archive, _report);
      final fault = _ProfileWriteFault(prefs)..rejectReportErasure = true;
      final held = ProfileRepository(fault, vault);
      await held.update(_profile, _replacement);
      expect((await vault.retrieve(_profile.id))?.secret, _replacement.secret);
      expect(held.readRestoreTests(_profile, [archive]), isEmpty);
      expect(
        ProfileRepository(prefs, vault).readRestoreTests(_profile, [archive]),
        isEmpty,
      );
    },
  );

  test(
    'quarantine hides a pending report write under a replacement token',
    () async {
      final fault = _ProfileWriteFault(prefs)
        ..rejectedReportWrites = 1
        ..rejectReportErasure = true;
      final held = ProfileRepository(fault, vault);
      await expectLater(
        held.saveRestoreTest(_profile, archive, _report),
        throwsStateError,
      );
      expect(held.readRestoreTests(_profile, [archive]), isEmpty);
      vault.onReplacement = () => expect(
        ProfileRepository(prefs, vault).readRestoreTests(_profile, [archive]),
        isEmpty,
      );
      await held.update(_profile, _replacement);
      expect(
        ProfileRepository(prefs, vault).readRestoreTests(_profile, [archive]),
        isEmpty,
      );
    },
  );

  test(
    'an unacknowledged quarantine aborts the edit without replacing reports',
    () async {
      await repository.saveRestoreTest(_profile, archive, _report);
      final fault = _ProfileWriteFault(prefs)..rejectedReportWrites = 1;
      final held = ProfileRepository(fault, vault);
      await expectLater(held.update(_profile, _replacement), throwsStateError);
      expect(vault.writes, 1);
      expect(
        ProfileRepository(prefs, vault).readRestoreTests(_profile, [archive]),
        {archive: _report},
      );
    },
  );

  test(
    'reports stay read-only until app restart after token rollback',
    () async {
      final second = _archive(index: 1);
      await repository.saveRestoreTest(_profile, archive, _report);
      vault.failNextReplacement = true;
      await expectLater(
        repository.update(_profile, _replacement),
        throwsStateError,
      );
      expect(repository.canEditRestoreTests(_profile.id), isFalse);
      await expectLater(
        repository.saveRestoreTest(_profile, second, _correction),
        throwsStateError,
      );
      await expectLater(
        repository.saveRestoreTest(_profile, archive, null),
        throwsStateError,
      );
      expect(repository.readRestoreTests(_profile, [archive, second]), {
        archive: _report,
      });
      expect(prefs.getString(key), contains(_report.day));
      final reopened = ProfileRepository(prefs, vault);
      expect(reopened.canEditRestoreTests(_profile.id), isTrue);
      expect(reopened.readRestoreTests(_profile, [archive, second]), isEmpty);
      await reopened.saveRestoreTest(_profile, second, _correction);
      expect(reopened.readRestoreTests(_profile, [archive, second]), {
        second: _correction,
      });
    },
  );

  test('changing certificate trust invalidates old local reports', () async {
    await repository.saveRestoreTest(_profile, archive, _report);
    const insecure = ConnectionProfile(
      id: 'a',
      name: 'Test',
      endpoint: 'https://server.example:8006',
      allowInvalidCertificates: true,
    );
    await repository.updateConfigurationMetadata(insecure);
    expect(repository.readRestoreTests(insecure, [archive]), isEmpty);
    expect(prefs.get(key), isNull);
    await expectLater(
      repository.saveRestoreTest(_profile, archive, _report),
      throwsStateError,
    );
  });

  test('UTC day must be real and between archive creation and today', () {
    final now = DateTime.utc(2024, 3, 1);
    for (final invalid in [
      '',
      '2024-2-29',
      '2024-02-27',
      '2024-02-30',
      '2024-03-02',
      '2024-02-29T10:00:00Z',
      '2024-02-29\n',
    ]) {
      expect(restoreTestDayError(invalid, archive, now: now), isNotNull);
    }
    for (final valid in ['2024-02-28', '2024-02-29', '2024-03-01']) {
      expect(restoreTestDayError(valid, archive, now: now), isNull);
    }
    expect(
      restoreTestDayError(
        '2024-02-28',
        archive,
        now: DateTime.utc(2024, 2, 28),
      ),
      isNotNull,
    );
  });

  test(
    'exact archive report survives reopening without raw identifiers',
    () async {
      await repository.saveRestoreTest(_profile, archive, _report);
      final stored = prefs.getString(key)!;
      for (final value in [
        archive.node,
        archive.storage,
        'vzdump',
        _profile.endpoint,
        _profile.name,
        _credentials.tokenId,
        _credentials.secret,
      ]) {
        expect(stored, isNot(contains(value)));
      }
      final restored = ProfileRepository(prefs, vault);
      final same = _archive();
      expect(
        restored.readRestoreTests(_profile, [
          same,
          _archive(index: 1),
          _archive(node: 'other'),
          _archive(vmid: 102),
          _archive(kind: 'lxc'),
          _archive(store: 'remote'),
          _archive(size: 12346),
          _archive(hour: 10),
        ]),
        {same: _report},
      );
      expect(vault.writes, 1);
    },
  );

  test(
    'per-profile edits serialize and clearing one preserves others',
    () async {
      final second = _archive(index: 1);
      await repository.save(_other, _credentials);
      await Future.wait([
        repository.saveRestoreTest(_profile, archive, _report),
        repository.saveRestoreTest(_profile, second, _report),
        repository.saveRestoreTest(_profile, archive, _correction),
        repository.saveRestoreTest(_other, archive, _report),
      ]);
      expect(repository.readRestoreTests(_profile, [archive, second]), {
        archive: _correction,
        second: _report,
      });
      await repository.saveRestoreTest(_profile, archive, null);
      expect(repository.readRestoreTests(_profile, [archive, second]), {
        second: _report,
      });
      await repository.delete(_profile.id);
      expect(prefs.get(key), isNull);
      expect(repository.readRestoreTests(_other, [archive]), {
        archive: _report,
      });
      await expectLater(
        repository.saveRestoreTest(_profile, archive, _report),
        throwsStateError,
      );
      expect(prefs.get(key), isNull);
    },
  );

  test(
    'expired reviews, future reports and profile replacements fail closed',
    () async {
      await repository.saveRestoreTest(
        _profile,
        archive,
        _report,
        canWrite: () => false,
      );
      expect(prefs.get(key), isNull);
      await expectLater(
        repository.saveRestoreTest(_profile, archive, (
          day: '2999-01-01',
          outcome: RestoreTestOutcome.restored,
        )),
        throwsFormatException,
      );
      await repository.saveRestoreTest(_profile, archive, _report);
      await repository.update(_profile, _credentials);
      expect(prefs.get(key), isNull);
      await repository.saveRestoreTest(_profile, archive, _report);
      const moved = ConnectionProfile(
        id: 'a',
        name: 'Test',
        endpoint: 'https://elsewhere.example:8006',
      );
      await repository.updateConfigurationMetadata(moved);
      expect(prefs.get(key), isNull);
      await expectLater(
        repository.saveRestoreTest(_profile, archive, _report),
        throwsStateError,
      );
    },
  );

  test(
    'corrupt preferences and unknown results cannot become reports',
    () async {
      await repository.saveRestoreTest(_profile, archive, _report);
      final raw = jsonDecode(prefs.getString(key)!) as Map;
      for (final item in [
        {},
        {'day': _report.day, 'outcome': 'verified'},
        {'day': '2024-02-30', 'outcome': 'restored'},
        {'day': '2024-02-27', 'outcome': 'restored'},
        {'day': '2999-01-01', 'outcome': 'restored'},
      ]) {
        await prefs.setString(key, jsonEncode({raw.keys.first: item}));
        expect(repository.readRestoreTests(_profile, [archive]), isEmpty);
      }
      await prefs.setString(key, '{');
      expect(repository.readRestoreTests(_profile, [archive]), isEmpty);
      await prefs.setBool(key, false);
      expect(repository.readRestoreTests(_profile, [archive]), isEmpty);
    },
  );

  test('a failed device write never appears as a saved report', () async {
    final held = ProfileRepository(_RejectedWrite(prefs), vault);
    await expectLater(
      held.saveRestoreTest(_profile, archive, _report),
      throwsStateError,
    );
    expect(held.readRestoreTests(_profile, [archive]), isEmpty);
  });

  test('storage is bounded and recently edited reports are retained', () async {
    final archives = [
      for (var i = 0; i <= maxRestoreTests; i++) _archive(index: i),
    ];
    for (final item in archives.take(maxRestoreTests)) {
      await repository.saveRestoreTest(_profile, item, _report);
    }
    await repository.saveRestoreTest(_profile, archives.first, _correction);
    await repository.saveRestoreTest(_profile, archives.last, _report);
    final reports = repository.readRestoreTests(_profile, archives);
    expect(reports, hasLength(maxRestoreTests));
    expect(reports[archives.first], _correction);
    expect(reports[archives[1]], isNull);
    expect(reports[archives.last], _report);
  });
}
