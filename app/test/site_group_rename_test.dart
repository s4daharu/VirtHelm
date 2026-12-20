import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Synthetic local preference platform only.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/background_checks.dart';
import 'package:virthelm/core/connection_site_groups.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/connections_page.dart';

const key = 'profile_metadata_v1';
ConnectionProfile profile(String id) => ConnectionProfile(
  id: id,
  name: 'Office $id',
  endpoint: 'https://$id.example:8006',
);
Map<String, dynamic> row(String id, String? group) => {
  ...profile(id).toJson(),
  'futureExtension': {
    'id': id,
    'flags': [1, 3],
  },
  if (group != null)
    ConnectionSiteRoster.labelKey: ConnectionSiteRoster.annotation(
      profile(id),
      group,
    ),
};

class _Store extends InMemorySharedPreferencesStore {
  _Store(List<dynamic> rows)
    : super.withData({
        'flutter.$key': jsonEncode(rows),
        'flutter.active_profile_v1': 'c',
      });
  int writes = 0;
  bool applyOnFailure = false;
  final started = Completer<void>();
  Completer<bool>? delay;
  Completer<void>? reloadStarted, releaseReload;
  @override
  Future<Map<String, Object>> getAll() async {
    final snapshot = await super.getAll();
    final started = reloadStarted;
    if (started != null) {
      reloadStarted = null;
      started.complete();
      await releaseReload!.future;
    }
    return snapshot;
  }

  @override
  Future<bool> setValue(String type, String pref, Object value) async {
    if (pref == 'flutter.$key') {
      writes++;
      if (!started.isCompleted) started.complete();
      final block = delay;
      if (block != null && !await block.future) {
        if (applyOnFailure) await super.setValue(type, pref, value);
        return false;
      }
    }
    return super.setValue(type, pref, value);
  }
}

class _Denied implements CredentialVault {
  int touches = 0;
  bool fixtureLifecycle = false;
  @override
  Future<void> remove(String id) async {
    if (!fixtureLifecycle) touches++;
  }

  @override
  Future<void> store(String id, ApiCredentials _) async {
    if (!fixtureLifecycle) touches++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    touches++;
    throw StateError('Unexpected vault access');
  }
}

class _Scheduler implements BackgroundCheckScheduler {
  int calls = 0;
  final configured = {'a', 'b', 'c'};
  Completer<void>? started, release;
  @override
  Future<void> disable(String id, {bool clearPolicy = false}) async {
    calls++;
    if (started != null) {
      started!.complete();
      await release!.future;
      throw StateError('Synthetic cancellation before removing the connection');
    }
    configured.remove(id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls++;
    return super.noSuchMethod(invocation);
  }
}

class _Lock implements AppLockPlatform {
  bool enabled = false;
  @override
  Future<bool> readAppLock() async => enabled;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction _) async =>
      AppLockProof.verified;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Store store;
  late SharedPreferences prefs;
  late AppController c, other;
  late ProfileRepository repo, peer;
  late AppLockController lock;
  late _Denied vault;
  late _Scheduler scheduler;
  late GlobalKey<NavigatorState> nav;
  late int gateways;
  final original = [row('a', 'North'), row('b', 'North'), row('c', 'East')];
  setUp(() async {
    final previous = SharedPreferencesStorePlatform.instance;
    store = _Store(original);
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferencesStorePlatform.instance = previous;
      SharedPreferences.resetStatic();
    });
    prefs = await SharedPreferences.getInstance();
    vault = _Denied();
    scheduler = _Scheduler();
    repo = ProfileRepository(prefs, vault);
    peer = ProfileRepository(prefs, vault);
    gateways = 0;
    AppController controller(ProfileRepository r) =>
        AppController(
            repository: r,
            backgroundCheckScheduler: scheduler,
            gatewayFactory: (_, _) {
              gateways++;
              throw StateError('No gateway');
            },
          )
          ..profiles = r.readProfiles()
          ..active = profile('c');
    c = controller(repo);
    other = controller(peer);
    lock = AppLockController(_Lock());
    await lock.load();
    nav = GlobalKey<NavigatorState>();
  });
  tearDown(() {
    c.dispose();
    other.dispose();
    lock.dispose();
    expect(vault.touches, 0);
    expect(gateways, 0);
  });
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
    // Repository and mock platform futures are created by the real-async
    // fixture; frame settling alone need not advance that event queue.
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester t, {
    ValueNotifier<AppController>? source,
  }) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpWidget(
      AppLockScope(
        lock: lock,
        child: MaterialApp(
          navigatorKey: nav,
          home: source == null
              ? ConnectionsPage(controller: c)
              : ValueListenableBuilder<AppController>(
                  valueListenable: source,
                  builder: (_, value, _) => ConnectionsPage(controller: value),
                ),
        ),
      ),
    );
    await tap(t, find.byKey(const Key('site-group-filter')));
    await tap(t, find.text('Site: North').last);
    await tap(t, find.text('Rename group'));
    await t.enterText(find.byKey(const Key('site-rename-input')), 'West');
    await tap(t, find.text('Preview rename'));
  }

  testWidgets(
    'preview complete exact members; commit once preserves every other field and the active selection',
    (t) async {
      await open(t);
      expect(find.text('North → West'), findsOneWidget);
      expect(find.text(profile('a').endpoint), findsOneWidget);
      expect(find.text(profile('b').endpoint), findsOneWidget);
      expect(find.text(profile('c').endpoint), findsNothing);
      expect(store.writes, 0);
      await tap(t, find.text('Confirm rename'));
      expect(
        store.writes,
        1,
        reason: t
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join(' | '),
      );
      expect(jsonDecode(prefs.getString(key)!), [
        row('a', 'West'),
        row('b', 'West'),
        row('c', 'East'),
      ]);
      expect(repo.activeId, 'c');
    },
  );
  testWidgets('cancel preview without writing any metadata', (t) async {
    await open(t);
    await tap(t, find.text('Cancel'));
    expect(store.writes, 0);
  });
  testWidgets(
    'cover and uncover in the same frame permanently retires retained confirm',
    (t) async {
      await open(t);
      final old = t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm rename'),
          )
          .onPressed!;
      nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const SizedBox()),
      );
      nav.currentState!.pop();
      old();
      await t.pumpAndSettle();
      expect(store.writes, 0);
      expect(find.text('Confirm rename'), findsNothing);
    },
  );
  Future<SiteGroupChange> save(
    AppController ctrl,
    SiteGroupRenameReview review, [
    String name = 'West',
  ]) => ctrl.renameConnectionSite(review, name, routeCurrent: () => true);

  test(
    'an exact writer refuses a preview from a different controller; no merges or aliases',
    () async {
      final review = c.beginSiteGroupRename('North')!;
      expect(await save(other, review), SiteGroupChange.stale);
      for (final invalid in [
        'North',
        'NORTH',
        'All sites',
        'Ｕｎｇｒｏｕｐｅｄ',
        'Ｎｏｒｔｈ',
        'East',
        'ｅａｓｔ',
        ' East',
        'Bad\u034f',
        'x' * 41,
        '',
      ]) {
        expect(await save(c, review, invalid), SiteGroupChange.invalid);
      }
      expect(store.writes, 0);
    },
  );

  test(
    'complete roster only: member and roster caps, malformed, alias and duplicate member identities',
    () {
      void check(List<dynamic> rows, bool allowed) {
        final roster = ConnectionSiteRoster.read(jsonEncode(rows));
        final profiles = rows
            .whereType<Map<String, dynamic>>()
            .where((r) => r['name'] is String)
            .map(ConnectionProfile.fromJson)
            .toList();
        expect(roster.renameMembers('North', profiles) != null, allowed);
      }

      check(List.generate(16, (i) => row('s$i', 'North')), true);
      check(List.generate(17, (i) => row('s$i', 'North')), false);
      check(
        List.generate(128, (i) => row('s$i', i == 0 ? 'North' : null)),
        true,
      );
      check(
        List.generate(129, (i) => row('s$i', i == 0 ? 'North' : null)),
        false,
      );
      check([...original, 0], false);
      check([...original, row('d', 'Ｎｏｒｔｈ')], false);
      check([
        ...original,
        {...row('d', null), 'name': 'ＯＦＦＩＣＥ a'},
      ], false);
      check([
        ...original,
        {...row('d', null), 'name': 'Example\u200b'},
      ], false);
      check([...original, row('a', null)], false);
      check([
        ...original,
        {...row('d', 'North'), 'allowInvalidCertificates': true},
      ], false);
    },
  );

  test(
    'peer metadata and active selection changes invalidate review immediately, including ABA',
    () async {
      final first = c.beginSiteGroupRename('North')!;
      final edit = peer.updateMetadata(profile('b').withServerVersion('9.2'));
      expect(c.beginSiteGroupRename('North'), isNull);
      expect(await save(c, first), SiteGroupChange.stale);
      await edit;
      final second = c.beginSiteGroupRename('North')!;
      await peer.setActive('a');
      await peer.setActive('c');
      expect(await save(c, second), SiteGroupChange.stale);
      final third = c.beginSiteGroupRename('North')!;
      final changed = ConnectionProfile(
        id: 'a',
        name: profile('a').name,
        endpoint: profile('a').endpoint,
        allowInvalidCertificates: true,
      );
      await peer.updateConfigurationMetadata(changed);
      await peer.updateConfigurationMetadata(profile('a'));
      expect(await save(c, third), SiteGroupChange.stale);
      expect(store.writes, 3);
    },
  );

  test(
    'removing and readding the same id, origin, TLS and name cannot inherit review or label',
    () async {
      final review = c.beginSiteGroupRename('North')!;
      vault.fixtureLifecycle = true;
      try {
        await peer.delete('a');
        await peer.save(
          profile('a'),
          const ApiCredentials(
            tokenId: 'synthetic@pve!fixture',
            secret: 'fixture',
          ),
        );
        await peer.setActive('c');
      } finally {
        vault.fixtureLifecycle = false;
      }
      expect(await save(c, review), SiteGroupChange.stale);
      expect(repo.connectionSites.groupOf(profile('a')), isNull);
      expect(store.writes, 2);
    },
  );

  for (final acknowledged in [true, false]) {
    test(
      'physically delayed acknowledgement $acknowledged withholds labels across owners and serializes ordinary edits',
      () async {
        final review = c.beginSiteGroupRename('North')!,
            earlier = other.beginSiteGroupRename('North')!;
        store.applyOnFailure = true;
        final ack = store.delay = Completer<bool>();
        final saving = save(c, review);
        await store.started.future;
        expect(store.writes, 1);
        expect(peer.connectionSites.indexOf(profile('a')), isNull);
        expect(other.beginSiteGroupRename('West'), isNull);
        expect(await save(other, earlier), SiteGroupChange.stale);
        final update = peer.updateMetadata(
          profile('c').withServerVersion('9.2.0'),
        );
        final updateOutcome = acknowledged
            ? update
            : expectLater(update, throwsStateError);
        await Future<void>.delayed(Duration.zero);
        expect(store.writes, 1);
        store.delay = null;
        ack.complete(acknowledged);
        expect(
          await saving,
          acknowledged ? SiteGroupChange.saved : SiteGroupChange.unavailable,
        );
        await updateOutcome;
        if (acknowledged) {
          expect(store.writes, 2);
          expect(repo.readProfiles().last.lastServerVersion, '9.2.0');
          expect(repo.connectionSites.groupOf(profile('a')), 'West');
          expect(repo.connectionSites.groupOf(profile('c')), 'East');
        } else {
          expect(store.writes, 1);
          expect(repo.connectionSites.indexOf(profile('a')), isNull);
          expect(repo.readProfiles().last.lastServerVersion, isNull);
          final durable = await store.getAll();
          expect(jsonDecode(durable['flutter.$key'] as String), [
            row('a', 'West'),
            row('b', 'West'),
            row('c', 'East'),
          ]);
        }
        expect(await save(c, review), SiteGroupChange.stale);
        expect(repo.activeId, 'c');
      },
    );
  }
  test(
    'failed unacknowledged rename unavailable across owners until process restart; no automatic retry',
    () async {
      final review = c.beginSiteGroupRename('North')!;
      store.delay = Completer<bool>()..complete(false);
      expect(await save(c, review), SiteGroupChange.unavailable);
      expect(store.writes, 1);
      expect(peer.connectionSites.indexOf(profile('a')), isNull);
      expect(other.beginSiteGroupRename('North'), isNull);
      expect(other.beginSiteGroupRename('West'), isNull);
      expect(await save(c, review), SiteGroupChange.stale);
      const fixture = ApiCredentials(
        tokenId: 'synthetic@pve!fixture',
        secret: 'fixture',
      );
      await expectLater(peer.delete('a'), throwsStateError);
      await expectLater(peer.save(profile('d'), fixture), throwsStateError);
      await expectLater(peer.update(profile('a'), fixture), throwsStateError);
      await expectLater(
        peer.updateConfigurationMetadata(profile('a')),
        throwsStateError,
      );
      await expectLater(peer.updateMetadata(profile('c')), throwsStateError);
      expect(
        await peer.changeSiteGroup(
          profile('a'),
          'South',
          expectedConfiguration: peer.offlineCacheScope('a'),
          expectedRevision: peer.siteGroupRevision,
          authorize: () => true,
        ),
        SiteGroupChange.unavailable,
      );
      await peer.setActive('b');
      expect(repo.activeId, 'b');
      final selected = other.active, generation = other.siteGroupEditSession;
      await expectLater(
        other.updateConnection(
          profileId: 'c',
          name: 'edited',
          address: profile('c').endpoint,
        ),
        throwsA(isA<PveFailure>()),
      );
      await expectLater(other.deleteProfile('c'), throwsA(isA<PveFailure>()));
      await expectLater(
        other.connect(
          name: 'New',
          address: profile('d').endpoint,
          tokenId: 'test@pve!fixture',
          secret: 'fixture',
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(other.active, same(selected));
      expect(other.siteGroupEditSession, generation);
      expect(scheduler.calls, 0);
      expect(scheduler.configured, {'a', 'b', 'c'});
      expect(store.writes, 1);
    },
  );
  testWidgets('background then resume: a retained confirm never writes', (
    t,
  ) async {
    await open(t);
    final old = t
        .widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Confirm rename'),
        )
        .onPressed!;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    old();
    await t.pumpAndSettle();
    expect(store.writes, 0);
    expect(find.text('Confirm rename'), findsNothing);
  });
  testWidgets(
    'edit after preview invalidates retained confirm, even with a new identical preview',
    (t) async {
      await open(t);
      final old = t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm rename'),
          )
          .onPressed!;
      await tap(t, find.text('Edit name'));
      await tap(t, find.text('Preview rename'));
      old();
      await t.pumpAndSettle();
      expect(store.writes, 0);
    },
  );
  testWidgets('lock then unlock: no revived preview or retained confirm', (
    t,
  ) async {
    lock.dispose();
    lock = AppLockController(_Lock()..enabled = true);
    await lock.load();
    await lock.authenticate(AppLockAction.open);
    await open(t);
    final old = t
        .widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Confirm rename'),
        )
        .onPressed!;
    lock.profileChanged();
    await lock.authenticate(AppLockAction.open);
    old();
    await t.pumpAndSettle();
    expect(store.writes, 0);
    expect(find.text('Confirm rename'), findsNothing);
  });
  for (final fromPbs in [true, false]) {
    test(
      'a shared-cache reload (PBS: $fromPbs) cannot restore pre-rename labels after acknowledgement',
      () async {
        final review = c.beginSiteGroupRename('North')!;
        final started = store.reloadStarted = Completer<void>();
        final release = store.releaseReload = Completer<void>();
        final reload = fromPbs
            ? peer.pbsEndpointPresets.reload(isCurrent: () => true)
            : peer.reloadDisplayPreferences();
        await started.future;
        final saving = save(c, review);
        await Future<void>.delayed(Duration.zero);
        expect(store.writes, 0);
        release.complete();
        await reload;
        expect(await saving, SiteGroupChange.saved);
        expect(repo.connectionSites.groupOf(profile('a')), 'West');
        expect(peer.connectionSites.groupOf(profile('b')), 'West');
        expect(store.writes, 1);
      },
    );
  }
  testWidgets(
    'replacing the source controller retires a retained confirm without rebinding to same preferences',
    (t) async {
      final source = ValueNotifier(c);
      addTearDown(source.dispose);
      await open(t, source: source);
      final old = t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm rename'),
          )
          .onPressed!;
      source.value = other;
      await t.pump();
      old();
      await t.pumpAndSettle();
      expect(store.writes, 0);
      expect(find.text('Confirm rename'), findsNothing);
    },
  );
  testWidgets(
    'write failure discloses neither optimistic nor old assignment on returning to Connections',
    (t) async {
      await open(t);
      store.delay = Completer<bool>()..complete(false);
      await tap(t, find.text('Confirm rename'));
      expect(
        find.textContaining('Fully restart VirtHelm'),
        findsOneWidget,
        reason: t
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join(' | '),
      );
      await tap(t, find.text('Close'));
      expect(find.text('Site rename not confirmed'), findsOneWidget);
      expect(find.text('Site: West'), findsNothing);
      expect(find.text('Site: North'), findsNothing);
      expect(find.text('Site filter: North'), findsNothing);
      await tap(t, find.text('Clear site filter'));
      final add = t.widget<FilledButton>(
        find.byKey(const Key('connections-add')),
      );
      expect(add.onPressed, isNull);
      await tap(t, find.byKey(const Key('connection-actions-c')));
      for (final action in ['edit', 'remove']) {
        expect(
          t
              .widget<PopupMenuItem>(
                find.byKey(ValueKey('connection-$action-c')),
              )
              .enabled,
          isFalse,
        );
      }
      expect(scheduler.calls, 0);
      expect(c.active!.id, 'c');
      expect(store.writes, 1);
    },
  );
  test(
    'unrepresentable or duplicate unknown fields refuse a whole-key rewrite',
    () async {
      final raw = jsonEncode(original);
      for (final prefix in [
        '"extra":1e400,',
        '"extra":1,"extra":2,',
        '"extra":123456789123456789123456789,',
      ]) {
        await prefs.setString(key, raw.replaceFirst('{', '{$prefix'));
        expect(c.beginSiteGroupRename('North'), isNull);
      }
      expect(store.writes, 3); // test fixture installations only
    },
  );
  test('never widens the existing 64 KiB metadata inspection bound', () async {
    final padded = [
      ...original.take(2),
      {...original.last, 'padding': ''},
    ];
    padded.last['padding'] = 'x' * (65530 - jsonEncode(padded).length);
    final raw = jsonEncode(padded);
    expect(raw.length, 65530);
    await prefs.setString(key, raw);
    final review = c.beginSiteGroupRename('North')!;
    expect(await save(c, review, 'W' * 40), SiteGroupChange.unavailable);
    expect(prefs.getString(key), raw);
    expect(store.writes, 1);
    expect(repo.siteRenameUnconfirmed, isFalse);
  });
  test(
    'an active profile cannot silently change origin with the same id',
    () async {
      final review = c.beginSiteGroupRename('North')!;
      c.active = ConnectionProfile(
        id: 'c',
        name: profile('c').name,
        endpoint: 'https://else.example:8006',
      );
      expect(await save(c, review), SiteGroupChange.stale);
      expect(c.beginSiteGroupRename('North'), isNull);
      expect(store.writes, 0);
    },
  );
  test(
    'single-profile edit cannot use a revision captured during a peer rename acknowledgement',
    () async {
      final review = c.beginSiteGroupRename('North')!;
      final ack = store.delay = Completer<bool>();
      final saving = save(c, review);
      await store.started.future;
      final lateEdit = peer.changeSiteGroup(
        profile('a'),
        'Other',
        expectedConfiguration: peer.offlineCacheScope('a'),
        expectedRevision: peer.siteGroupRevision,
        authorize: () => true,
      );
      store.delay = null;
      ack.complete(true);
      expect(await saving, SiteGroupChange.saved);
      expect(await lateEdit, SiteGroupChange.stale);
      expect(store.writes, 1);
      expect(peer.connectionSites.groupOf(profile('a')), 'West');
    },
  );
  test(
    'a peer Remove already waiting in scheduler preflight invalidates the old rename before repository mutation',
    () async {
      final review = c.beginSiteGroupRename('North')!;
      final started = scheduler.started = Completer<void>();
      final release = scheduler.release = Completer<void>();
      final remove = expectLater(other.deleteProfile('b'), throwsStateError);
      await started.future;
      expect(c.beginSiteGroupRename('North'), isNull);
      expect(await save(c, review), SiteGroupChange.stale);
      expect(store.writes, 0);
      release.complete();
      await remove;
      expect(c.beginSiteGroupRename('North'), isNotNull);
      expect(await save(c, review), SiteGroupChange.stale);
      expect(scheduler.configured, {'a', 'b', 'c'});
      expect(store.writes, 0);
    },
  );
}
