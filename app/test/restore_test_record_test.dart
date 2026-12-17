import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/restore_test_record.dart';

class _Vault implements CredentialVault {
  int writes = 0;

  @override
  Future<void> store(String id, ApiCredentials credentials) async => writes++;

  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;

  @override
  Future<void> remove(String id) async {}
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
