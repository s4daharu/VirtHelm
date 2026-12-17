import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Reproduce the real platform cache behavior, as in portable_settings_apply_test.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_endpoint_presets.dart';
import 'package:virthelm/core/profile_repository.dart';

PbsEndpointPreset _preset(String address, [String label = 'Lab backup']) =>
    PbsEndpointPreset.create(address: address, label: label);

final class _Storage implements PbsPresetStorage {
  Object? saved;
  Completer<bool>? held;
  bool reloadFailed = false;
  bool optimisticOnly = false;
  Object? pending;
  int writes = 0;

  @override
  Object? read() => pending ?? saved;

  @override
  Future<bool> write(String raw) async {
    writes++;
    pending = raw;
    final accepted = await (held?.future ?? Future.value(true));
    if (accepted && !optimisticOnly) saved = raw;
    return accepted;
  }

  @override
  Future<void> reload() async {
    if (reloadFailed) throw StateError('Private diagnostic');
    pending = null;
  }
}

final class _NeverVault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async =>
      fail('Unexpected PBS vault write');
  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      fail('Unexpected PBS vault read');
  @override
  Future<void> remove(String id) async => fail('Unexpected PBS vault remove');
}

final class _ConcurrentNativeStore extends InMemorySharedPreferencesStore {
  _ConcurrentNativeStore() : super.withData({'flutter.ui_theme_v1': 'light'});

  final resumeReload = Completer<void>();
  final reloadStarted = Completer<void>();
  final writes = <String>[];
  bool rejectPbs = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes.add(key);
    if (rejectPbs && key == 'flutter.$pbsEndpointPresetsKey') {
      return Future.value(false);
    }
    return super.setValue(valueType, key, value);
  }

  @override
  Future<Map<String, Object>> getAll() async {
    final captured = await super.getAll();
    if (rejectPbs && !reloadStarted.isCompleted) {
      reloadStarted.complete();
      await resumeReload.future;
    }
    return captured;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'PBS readback cannot clobber a queued unrelated preference update',
    () async {
      final native = _ConcurrentNativeStore();
      final previous = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = native;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
      });
      final prefs = await SharedPreferences.getInstance();
      final profiles = ProfileRepository(prefs, _NeverVault());
      final pbs = profiles.pbsEndpointPresets;
      native.rejectPbs = true;
      final pending = pbs.save(
        _preset('test.example'),
        expected: pbs.snapshot,
        isCurrent: () => true,
      );
      await native.reloadStarted.future;
      final updateTheme = profiles.setThemePreference(AppThemePreference.dark);
      await Future<void>.delayed(Duration.zero);
      final attemptedWhileReloading = native.writes.contains(
        'flutter.ui_theme_v1',
      );
      native.resumeReload.complete();
      expect(await pending, PbsPresetChange.unconfirmed);
      await updateTheme;
      expect(attemptedWhileReloading, isFalse);
      expect(profiles.themePreference, AppThemePreference.dark);
      expect(pbs.snapshot.presets, isEmpty);
    },
  );

  test(
    'canonical preset and a later manual connect use the same strict HTTPS origin',
    () {
      for (final (raw, canonical, port) in [
        ('PBS.Example', 'https://pbs.example:8007', 8007),
        ('https://PBS.Example:443/', 'https://pbs.example:443', 443),
        ('[2001:db8::7]', 'https://[2001:db8::7]:8007', 8007),
        ('https://[2001:db8::7]:443/', 'https://[2001:db8::7]:443', 443),
        ('https://[2001:db8::7]:8443', 'https://[2001:db8::7]:8443', 8443),
      ]) {
        final selected = _preset(raw);
        expect(selected.address, canonical);
        PbsConnection connection(String address) => PbsConnection(
          address: address,
          tokenId: 'fixture@pbs!readonly',
          secret: 'test-only',
        );
        expect(connection(selected.address).origin.port, port);
        expect(connection(selected.address).origin, connection(raw).origin);
      }
    },
  );

  test(
    'preset accepts only existing safe HTTPS origin and plain label inputs',
    () {
      for (final invalid in [
        'http://bad.example',
        'https://bad.example/path',
        'https://user:secret@bad.example',
        'https://bad.example?token=private',
        'https://bad.example#private',
        r'https://bad.example\suffix',
        'https://bad.example:0',
        'https://[::1%25link]:443',
      ]) {
        expect(() => _preset(invalid), throwsFormatException);
      }
      for (final invalid in [
        '',
        'Lab\nbackup',
        'Lab\u202ebackup',
        'user@pbs!token',
        'x' * 49,
      ]) {
        expect(() => _preset('pbs.example', invalid), throwsFormatException);
      }
    },
  );

  test(
    'persist only two local metadata fields and reload exact origins',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = ProfileRepository(prefs, _NeverVault()).pbsEndpointPresets;
      expect(
        await store.save(
          _preset('pbs.example:443'),
          expected: store.snapshot,
          isCurrent: () => true,
        ),
        PbsPresetChange.saved,
      );
      expect(prefs.getKeys(), {pbsEndpointPresetsKey});
      expect(jsonDecode(prefs.getString(pbsEndpointPresetsKey)!), [
        1,
        [
          ['Lab backup', 'https://pbs.example:443'],
        ],
      ]);
      final read = ProfileRepository(prefs, _NeverVault()).pbsEndpointPresets;
      expect(read.snapshot.presets.single.address, 'https://pbs.example:443');
      expect(
        await read.remove(
          read.snapshot.presets.single,
          expected: read.snapshot,
          isCurrent: () => true,
        ),
        PbsPresetChange.saved,
      );
      expect(read.snapshot.presets, isEmpty);
    },
  );

  test(
    'bad or ambiguous saved data never becomes an address or gets silently overwritten',
    () async {
      for (final raw in <Object>[
        true,
        '{broken',
        jsonEncode([2, []]),
        jsonEncode([
          1,
          [
            ['label', 'https://pbs.example'],
          ],
        ]), // port absent
        jsonEncode([
          1,
          [
            ['label', 'https://pbs.example:443', 'private'],
          ],
        ]),
        jsonEncode([
          1,
          [
            ['label', 'https://pbs.example:443'],
            ['shadow', 'https://pbs.example:443'],
          ],
        ]),
        jsonEncode([
          1,
          List.generate(9, (i) => ['p', 'https://pbs$i.example:443']),
        ]),
        'x' * 8193,
      ]) {
        final storage = _Storage()..saved = raw;
        final repo = PbsPresetRepository(storage);
        expect(repo.snapshot.available, isFalse);
        expect(repo.snapshot.presets, isEmpty);
        expect(
          await repo.save(
            _preset('good.example'),
            expected: repo.snapshot,
            isCurrent: () => true,
          ),
          PbsPresetChange.unavailable,
        );
        expect(storage.writes, 0);
      }
    },
  );

  test(
    'canonical duplicates and the preset cap do not issue a write',
    () async {
      final store = _Storage();
      final repo = PbsPresetRepository(store);
      for (var index = 0; index < 8; index++) {
        expect(
          await repo.save(
            _preset('pbs$index.example'),
            expected: repo.snapshot,
            isCurrent: () => true,
          ),
          PbsPresetChange.saved,
        );
      }
      expect(
        await repo.save(
          _preset('HTTPS://PBS0.Example:8007/'),
          expected: repo.snapshot,
          isCurrent: () => true,
        ),
        PbsPresetChange.duplicate,
      );
      expect(
        await repo.save(
          _preset('ninth.example'),
          expected: repo.snapshot,
          isCurrent: () => true,
        ),
        PbsPresetChange.full,
      );
      expect(store.writes, 8);
    },
  );

  test(
    'serialized writes retire earlier snapshots and covered queued operations',
    () async {
      final stash = _Storage()..held = Completer<bool>();
      final repo = PbsPresetRepository(stash);
      final expected = repo.snapshot;
      final write = repo.save(
        _preset('first.example'),
        expected: expected,
        isCurrent: () => true,
      );
      final older = repo.save(
        _preset('second.example'),
        expected: expected,
        isCurrent: () => true,
      );
      var visible = true;
      final cover = repo.save(
        _preset('covered.example'),
        expected: expected,
        isCurrent: () => visible,
      );
      visible = false;
      await Future<void>.delayed(Duration.zero);
      expect(repo.snapshot.presets, isEmpty); // No optimistic publication.
      stash.held!.complete(true);
      expect(await write, PbsPresetChange.saved);
      expect(await older, PbsPresetChange.stale);
      expect(await cover, PbsPresetChange.stale);
      expect(stash.writes, 1);
      expect(
        repo.snapshot.presets.single.address,
        'https://first.example:8007',
      );
      expect(
        await repo.save(
          _preset('covered.example'),
          expected: repo.snapshot,
          isCurrent: () => false,
        ),
        PbsPresetChange.stale,
      );
      expect(stash.writes, 1);
    },
  );

  test(
    'an unacknowledged preferences write never exposes the optimistic cache',
    () async {
      final stash = _Storage()..held = Completer<bool>();
      final repo = PbsPresetRepository(stash);
      final pending = repo.save(
        _preset('unknown.example'),
        expected: repo.snapshot,
        isCurrent: () => true,
      );
      stash.held!.complete(false);
      expect(await pending, PbsPresetChange.unconfirmed);
      expect(repo.snapshot.presets, isEmpty);
      expect(repo.snapshot.available, isTrue);

      stash.reloadFailed = true;
      expect(
        await repo.save(
          _preset('third.example'),
          expected: repo.snapshot,
          isCurrent: () => true,
        ),
        PbsPresetChange.unconfirmed,
      );
      expect(repo.snapshot.available, isFalse);
      expect(repo.snapshot.presets, isEmpty);
    },
  );
}
