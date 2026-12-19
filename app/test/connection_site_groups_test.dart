import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Pinned platform interface injects ambiguous local writes, no platform service.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:virthelm/core/connection_site_groups.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';

const _key = 'profile_metadata_v1';
const a = ConnectionProfile(
  id: 'a',
  name: 'Office',
  endpoint: 'https://a.example:8006',
);
const b = ConnectionProfile(
  id: 'b',
  name: 'Office',
  endpoint: 'https://b.example:8006',
);
const moved = ConnectionProfile(
  id: 'a',
  name: 'Office',
  endpoint: 'https://new.example:8006',
);
const renamed = ConnectionProfile(
  id: 'a',
  name: 'Local alias',
  endpoint: 'https://a.example:8006',
);

class _BrokenStore extends InMemorySharedPreferencesStore {
  _BrokenStore()
    : super.withData({
        'flutter.profile_metadata_v1': jsonEncode([a.toJson(), b.toJson()]),
      });
  bool fail = false;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (fail && key == 'flutter.profile_metadata_v1') return false;
    return super.setValue(type, key, value);
  }

  @override
  Future<Map<String, Object>> getAll() async {
    if (fail) throw StateError('unavailable');
    return super.getAll();
  }
}

class _Vault implements CredentialVault {
  final entries = <String, ApiCredentials>{};
  int reads = 0;
  @override
  Future<void> store(String id, ApiCredentials v) async {
    entries[id] = v;
  }

  @override
  Future<void> remove(String id) async {
    entries.remove(id);
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    reads++;
    return entries[id];
  }
}

Future<({SharedPreferences prefs, ProfileRepository repo, _Vault vault})>
setup([List<dynamic>? rows]) async {
  SharedPreferences.setMockInitialValues({
    _key: jsonEncode(rows ?? [a.toJson(), b.toJson()]),
  });
  final prefs = await SharedPreferences.getInstance(), vault = _Vault();
  return (prefs: prefs, repo: ProfileRepository(prefs, vault), vault: vault);
}

Future<SiteGroupChange> assign(
  ProfileRepository r,
  ConnectionProfile p,
  String? value, {
  Object? config,
  Object? version,
  bool Function()? current,
}) => r.changeSiteGroup(
  p,
  value,
  expectedConfiguration: config ?? r.offlineCacheScope(p.id),
  expectedRevision: version ?? r.siteGroupRevision,
  authorize: current ?? () => true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a stale editor cannot overwrite an intervening annotation from another repository owner',
    () async {
      final s = await setup(),
          r = s.repo,
          peer = ProfileRepository(s.prefs, s.vault);
      final earlier = r.siteGroupRevision, original = r.offlineCacheScope(a.id);
      expect(await assign(peer, a, 'Fresh'), SiteGroupChange.saved);
      expect(
        await assign(r, a, 'Stale', version: earlier, config: original),
        SiteGroupChange.stale,
      );
      expect(r.connectionSites.groupOf(a), 'Fresh');
    },
  );
  test(
    'unconfirmed group write never erases a different saved label on ordinary profile version update',
    () async {
      final previous = SharedPreferencesStorePlatform.instance,
          store = _BrokenStore();
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
      });
      final prefs = await SharedPreferences.getInstance(),
          r = ProfileRepository(prefs, _Vault());
      expect(await assign(r, a, 'Old'), SiteGroupChange.saved);
      expect(await assign(r, b, 'Other'), SiteGroupChange.saved);
      store.fail = true;
      expect(await assign(r, a, 'Optimistic'), SiteGroupChange.unavailable);
      expect(r.connectionSites.groupOf(a), isNot('Optimistic'));
      store.fail = false;
      await r.updateMetadata(b.withServerVersion('9.2.0'));
      await prefs.reload();
      final cold = ProfileRepository(prefs, _Vault());
      expect(cold.connectionSites.groupOf(b), 'Other');
      expect(cold.connectionSites.groupOf(a), isNot('Optimistic'));
      expect(cold.readProfiles().last.lastServerVersion, '9.2.0');
    },
  );

  test(
    'normal writes through a temporarily oversized roster retain previously bound labels',
    () async {
      final s = await setup(), r = s.repo;
      await assign(r, a, 'Other');
      final rows = jsonDecode(s.prefs.getString(_key)!) as List;
      await s.prefs.setString(
        _key,
        jsonEncode([
          ...rows,
          ...List.generate(
            2047,
            (i) => {
              'id': 'extra-$i',
              'name': 'Lab',
              'endpoint': 'https://extra.example:8006',
            },
          ),
        ]),
      );
      expect(r.connectionSites.indexOf(a), isNull);
      await r.updateMetadata(b.withServerVersion('9.2.0'));
      await r.delete('extra-0'); // now inside the 2048 saved-profile view bound
      expect(r.connectionSites.groupOf(a), 'Other');
    },
  );

  test(
    'existing records migrate without a write; one local field persists independently of connection models',
    () async {
      final s = await setup([
        {...a.toJson(), 'future': 'preserve'},
        b.toJson(),
      ]);
      final before = s.prefs.getString(_key);
      expect(s.repo.connectionSites.groupsFor([a, b]), isEmpty);
      expect(s.prefs.getString(_key), before);
      expect(await assign(s.repo, a, 'Pune HQ'), SiteGroupChange.saved);
      final after = jsonDecode(s.prefs.getString(_key)!) as List;
      expect((after.first as Map)['future'], 'preserve');
      expect(after[1], b.toJson());
      await s.prefs.reload();
      final restarted = ProfileRepository(s.prefs, s.vault);
      expect(restarted.connectionSites.groupOf(a), 'Pune HQ');
      expect(restarted.connectionSites.groupOf(b), isNull);
      expect(restarted.readProfiles().map((p) => p.toJson()), [
        a.toJson(),
        b.toJson(),
      ]);
      expect(s.prefs.getKeys(), {_key});
      expect(restarted.activeId, isNull);
      expect(s.vault.reads, 0);
      expect(await assign(restarted, a, null), SiteGroupChange.saved);
      expect(restarted.connectionSites.groupsFor([a, b]), isEmpty);
    },
  );
  test(
    'bound label cannot follow mismatched persisted identity or trust',
    () async {
      final s = await setup();
      await assign(s.repo, a, 'Red');
      final original =
          (jsonDecode(s.prefs.getString(_key)!) as List).first as Map;
      for (final delta in [
        {'endpoint': moved.endpoint},
        {'allowInvalidCertificates': true},
        {'id': 'reused'},
      ]) {
        final changed = {...Map<String, dynamic>.from(original), ...delta};
        await s.prefs.setString(_key, jsonEncode([changed]));
        expect(
          s.repo.connectionSites.groupOf(ConnectionProfile.fromJson(changed)),
          isNull,
        );
      }
    },
  );
  test(
    'preserve labels on observations and rename, erase replacement and deletion even on same-ID re-add',
    () async {
      final s = await setup();
      final repo = s.repo;
      await assign(repo, a, 'West');
      await repo.updateMetadata(a.withServerVersion('9.2.0'));
      expect(repo.connectionSites.groupOf(a), 'West');
      await repo.updateConfigurationMetadata(renamed);
      expect(repo.connectionSites.groupOf(renamed), 'West');
      final oldScope = repo.offlineCacheScope(a.id),
          rev = repo.siteGroupRevision;
      await repo.updateConfigurationMetadata(moved);
      expect(repo.connectionSites.groupOf(moved), isNull);
      await repo.updateConfigurationMetadata(a);
      expect(
        await assign(repo, a, 'stale', config: oldScope, version: rev),
        SiteGroupChange.stale,
      );
      await assign(repo, a, 'North');
      final deleted = repo.offlineCacheScope(a.id);
      await repo.delete(a.id);
      await repo.save(
        a,
        const ApiCredentials(tokenId: 'mock@pve!example', secret: 'fixture'),
      );
      expect(repo.connectionSites.groupOf(a), isNull);
      expect(
        await assign(repo, a, 'stale', config: deleted),
        SiteGroupChange.stale,
      );
    },
  );
  test(
    'serialized local edits do not overwrite a newer choice or retired editor',
    () async {
      final s = await setup(), r = s.repo;
      final stale = r.siteGroupRevision;
      final first = assign(r, a, 'One'),
          second = assign(r, a, 'Two', version: stale);
      expect(await first, SiteGroupChange.saved);
      expect(await second, SiteGroupChange.stale);
      bool current = true;
      final pending = assign(r, a, null, current: () => current);
      current = false;
      expect(await pending, SiteGroupChange.stale);
      expect(r.connectionSites.groupOf(a), 'One');
      for (final invalid in [
        ' ',
        'Line\nBreak',
        'stale\u202eabc',
        '👌',
        'x' * 41,
      ]) {
        expect(await assign(r, a, invalid), SiteGroupChange.invalid);
      }
      expect(await assign(r, a, 'புனே'), SiteGroupChange.saved);
    },
  );
  test(
    'unusable, oversized and aliased identities do not acquire labels',
    () async {
      for (final rows in [
        <dynamic>[
          a.toJson(),
          {...a.toJson(), 'id': ' a '},
        ],
        <dynamic>[
          a.toJson(),
          {'id': 'a', 'name': 1},
        ],
        <dynamic>[
          {...a.toJson(), 'allowInvalidCertificates': 'true'},
        ],
        <dynamic>[
          a.toJson(),
          ...List.generate(2048, (i) => {'id': 'slot-i'}),
        ],
      ]) {
        final s = await setup(rows);
        final raw = s.prefs.getString(_key);
        expect(await assign(s.repo, a, 'No'), SiteGroupChange.stale);
        expect(s.prefs.getString(_key), raw);
      }
      expect(ConnectionSiteRoster.read('{').indexOf(a), isNull);
    },
  );
}
