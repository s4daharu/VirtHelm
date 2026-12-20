import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/guest_list_filter.dart';
import 'package:virthelm/core/guest_saved_view.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/portable_guest_filter.dart';

const _a = ConnectionProfile(
  id: 'a',
  name: 'North',
  endpoint: 'https://invalid.test',
);
const _b = ConnectionProfile(
  id: 'b',
  name: 'South',
  endpoint: 'https://test.invalid',
);
const _key = 'guest_saved_views_v1';

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) =>
      throw StateError('Unexpected vault read');
  @override
  Future<void> store(String id, ApiCredentials credentials) =>
      throw StateError('Unexpected vault write');
  @override
  Future<void> remove(String id) =>
      throw StateError('Unexpected vault removal');
}

class _Held extends InMemorySharedPreferencesStore {
  _Held()
    : super.withData({
        'flutter.profile_metadata_v1': jsonEncode([_a.toJson(), _b.toJson()]),
      });
  final entered = Completer<void>(), gate = Completer<bool>();
  final themeEntered = Completer<void>(), themeGate = Completer<void>();
  bool holdTheme = false, holdGuest = true;
  int reads = 0, writes = 0;
  @override
  Future<Map<String, Object>> getAll() {
    reads++;
    return super.getAll();
  }

  Future<bool> putFixture(String key, String value) =>
      super.setValue('String', key, value);
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (holdTheme && key == 'flutter.ui_theme_v1') {
      themeEntered.complete();
      await themeGate.future;
    }
    if (key == 'flutter.$_key') {
      writes++;
      if (!entered.isCompleted) entered.complete();
      if (holdGuest && !await gate.future) return false;
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final filter = PortableGuestFilter.parse(
    'virthelm:guest-filter:v1/running/lxc/name',
  )!;
  for (final accepted in [false, true]) {
    test(
      'optimistic write is fenced across owners and ack belongs only to original destination: $accepted',
      () async {
        final previous = SharedPreferencesStorePlatform.instance;
        final store = _Held();
        SharedPreferencesStorePlatform.instance = store;
        SharedPreferences.resetStatic();
        addTearDown(() {
          SharedPreferencesStorePlatform.instance = previous;
          SharedPreferences.resetStatic();
        });
        final prefs = await SharedPreferences.getInstance();
        final r = ProfileRepository(prefs, _Vault()),
            other = ProfileRepository(prefs, _Vault());
        final c = AppController(repository: r)..active = _a;
        addTearDown(c.dispose);
        final revision = r.portableGuestRevision('a')!;
        final f = c.addGuestPreset(
          filter,
          'Original',
          access: c.guestPresetAccess!,
          revision: revision,
          authorize: () => true,
        );
        await store.entered.future;
        expect(other.portableGuestRevision('a'), isNull);
        expect(other.readGuestViews('a'), isEmpty);
        expect(
          await other.appendPortableGuestFilter(
            profileId: 'a',
            reviewedRevision: revision,
            filter: filter,
            localName: 'Raced',
            authorize: () => true,
          ),
          false,
        );
        c.active = _b;
        store.gate.complete(accepted);
        expect(await f, accepted);
        expect(store.writes, 1);
        expect(c.guestSavedViews, isEmpty);
        expect(
          other.readGuestViews('a').map((v) => v.name),
          accepted ? ['Original'] : isEmpty,
        );
        expect(other.readGuestViews('b'), isEmpty);
        expect(other.portableGuestRevision('a'), isNot(equals(revision)));
      },
    );
  }
  test(
    'unconfirmed import keeps the guest baseline without touching another repository’s in-flight theme write',
    () async {
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _Held()..holdTheme = true;
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
      });
      final prefs = await SharedPreferences.getInstance();
      final first = ProfileRepository(prefs, _Vault()),
          other = ProfileRepository(prefs, _Vault());
      final initialReads = store.reads;
      final import = first.appendPortableGuestFilter(
        profileId: _a.id,
        reviewedRevision: first.portableGuestRevision(_a.id)!,
        filter: filter,
        localName: 'Unconfirmed',
        authorize: () => true,
      );
      await store.entered.future;
      final theme = other.setThemePreference(AppThemePreference.dark);
      await store.themeEntered.future;
      expect(other.themePreference, AppThemePreference.dark);

      store.gate.complete(false);
      expect(await import, false);
      final seenWhilePending = other.themePreference;
      store.themeGate.complete();
      await theme;

      expect(store.reads, initialReads);
      expect(seenWhilePending, AppThemePreference.dark);
      expect(other.themePreference, AppThemePreference.dark);
      expect(other.readGuestViews(_a.id), isEmpty);
      expect(other.portableGuestRevision(_a.id), isNull);
      store.holdGuest = false;
      final ordinary = SavedGuestView.create(name: 'Ordinary');
      await other.saveGuestView(_a.id, ordinary);
      expect(first.readGuestViews(_a.id).single.toJson(), ordinary.toJson());
      expect(first.portableGuestRevision(_a.id), isNotNull);
      expect(other.themePreference, AppThemePreference.dark);
    },
  );
  test(
    'queue rechecks permit, revision and owner before dispatch; duplicate/capacity never upsert',
    () async {
      SharedPreferences.setMockInitialValues({
        'profile_metadata_v1': jsonEncode([_a.toJson(), _b.toJson()]),
      });
      final prefs = await SharedPreferences.getInstance();
      final r = ProfileRepository(prefs, _Vault()),
          c = AppController(repository: r)..active = _a;
      addTearDown(c.dispose);
      var authorized = true;
      final f = c.addGuestPreset(
        filter,
        'Denied',
        access: c.guestPresetAccess!,
        revision: r.portableGuestRevision('a')!,
        authorize: () => authorized,
      );
      authorized = false;
      expect(await f, false);
      expect(prefs.get(_key), isNull);
      final rev = r.portableGuestRevision('a')!;
      final pending = c.addGuestPreset(
        filter,
        'Stale',
        access: c.guestPresetAccess!,
        revision: rev,
        authorize: () => true,
      );
      final local = SavedGuestView.create(name: 'Kept', sort: GuestSort.vmid);
      final ordinary = r.saveGuestView('a', local);
      expect(await pending, false);
      await ordinary;
      Future<bool> add(String name) => c.addGuestPreset(
        filter,
        name,
        access: c.guestPresetAccess!,
        revision: r.portableGuestRevision('a')!,
        authorize: () => true,
      );
      expect(await add('KEPT'), false);
      expect(await add('Ｋｅｐｔ'), false);
      expect(await add('Ke\u200bpt'), false);
      expect(r.readGuestViews('a').single.toJson(), local.toJson());
      for (var i = 1; i < maxSavedGuestViews; i++) {
        expect(await add('Local $i'), true);
      }
      final bytes = prefs.get(_key);
      expect(await add('Overflow'), false);
      expect(prefs.get(_key), bytes);
    },
  );
  test(
    'strict reader refuses unknown scope, hidden rows and duplicate identities instead of repairing them',
    () async {
      SharedPreferences.setMockInitialValues({
        'profile_metadata_v1': jsonEncode([_a.toJson()]),
      });
      final prefs = await SharedPreferences.getInstance(),
          r = ProfileRepository(prefs, _Vault());
      final view = SavedGuestView.create(
        name: 'test',
        sort: GuestSort.name,
      ).toJson();
      for (final invalid in [
        null,
        [null],
        [view, view],
        [
          {...view, 'name': 'Test\u202ename'},
        ],
        [
          {...view, 'name': 'Test\u200bname'},
        ],
        [
          {...view, 'name': 'Test\u0007name'},
        ],
        [
          view,
          {...view, 'id': 'other', 'name': 'Ｔｅｓｔ'},
        ],

        [
          {...view, 'futureScope': 'tenant'},
        ],
        List.filled(13, view),
      ]) {
        await prefs.setString(_key, jsonEncode({'a': invalid}));
        expect(r.portableGuestRevision('a'), isNull);
      }
    },
  );
  test(
    'an append that would exceed the readable bound makes no platform write',
    () async {
      final key = 'flutter.$_key';
      // Keep existing unrelated-profile data intact, even when it nearly fills
      // the whole saved-view root. The strictly reviewed target list is empty.
      const max = 2 * 1024 * 1024;
      final baseline = jsonEncode({'a': [], 'b': 'x' * (max - 35)});
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _Held();
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
      });
      await store.putFixture(key, baseline);
      store.gate.complete(true);
      final prefs = await SharedPreferences.getInstance();
      final r = ProfileRepository(prefs, _Vault());
      final rev = r.portableGuestRevision(_a.id)!;
      expect(
        await r.appendPortableGuestFilter(
          profileId: _a.id,
          reviewedRevision: rev,
          filter: filter,
          localName: 'Too big',
          authorize: () => true,
        ),
        false,
      );
      expect(store.writes, 0);
      expect(prefs.getString(_key), baseline);
      expect(r.readGuestViews(_a.id), isEmpty);
    },
  );

  test(
    'receipt binds destination, observed raw roster and unambiguous profile label',
    () async {
      SharedPreferences.setMockInitialValues({
        'profile_metadata_v1': jsonEncode([_a.toJson(), _b.toJson()]),
      });
      final prefs = await SharedPreferences.getInstance(),
          r = ProfileRepository(prefs, _Vault());
      final revision = r.portableGuestRevision('a')!;
      expect(
        await r.appendPortableGuestFilter(
          profileId: 'b',
          reviewedRevision: revision,
          filter: filter,
          localName: 'Other',
          authorize: () => true,
        ),
        false,
      );
      final row = SavedGuestView.create(
        name: 'External edit',
        sort: GuestSort.cpu,
      );
      await prefs.setString(
        _key,
        jsonEncode({
          'a': [row.toJson()],
        }),
      );
      expect(r.portableGuestRevision('a'), isNot(equals(revision)));
      expect(
        await r.appendPortableGuestFilter(
          profileId: 'a',
          reviewedRevision: revision,
          filter: filter,
          localName: 'Stale',
          authorize: () => true,
        ),
        false,
      );
      expect(r.guestPresetDestinationCurrent(_a), true);
      await prefs.setString(
        'profile_metadata_v1',
        jsonEncode([
          _a.toJson(),
          {..._b.toJson(), 'name': 'Ｎｏｒｔｈ'},
        ]),
      );
      expect(r.guestPresetDestinationCurrent(_a), false);
    },
  );
}
