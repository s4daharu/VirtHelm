import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/saved_counts_pair_labels.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/connections_page.dart';

const _a = ConnectionProfile(
  id: 'a',
  name: 'Harbor',
  endpoint: 'https://a.invalid:8006',
);
const _b = ConnectionProfile(
  id: 'b',
  name: 'Ridge',
  endpoint: 'https://b.invalid:8006',
);

class _Vault implements CredentialVault {
  int touches = 0;
  @override
  Future<void> store(String id, ApiCredentials value) async {
    touches++;
  }

  @override
  Future<void> remove(String id) async {
    touches++;
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    touches++;
    return null;
  }
}

class _Lock implements AppLockPlatform {
  _Lock({this.enabled = false});
  final bool enabled;
  @override
  Future<bool> readAppLock() async => enabled;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction a) async =>
      enabled && a == AppLockAction.open
      ? AppLockProof.verified
      : AppLockProof.unavailable;
  @override
  Future<void> commitPolicy(AppLockAction a) async =>
      throw StateError('No writes');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppController c;
  late ProfileRepository repo;
  late AppLockController lock;
  late _Vault vault;
  late DateTime now;
  late OfflineOverview a, b;
  late int initialTouches, gateways;
  late GlobalKey<NavigatorState> nav;
  const credentials = ApiCredentials(
    tokenId: 'synthetic@pve!test',
    secret: 'never-render',
  );
  OfflineOverview sample(DateTime t, int guests) => OfflineOverview(
    fetchedAt: t,
    totalNodes: 3,
    onlineNodes: 2,
    totalGuests: guests,
    runningGuests: 2,
    stoppedGuests: 1,
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    vault = _Vault();
    repo = ProfileRepository(await SharedPreferences.getInstance(), vault);
    await repo.save(_a, credentials);
    await repo.save(_b, credentials);
    await repo.setOfflineOverviewEnabled(_a.id, true);
    await repo.setOfflineOverviewEnabled(_b.id, true);
    now = DateTime.now().toUtc();
    a = sample(now.subtract(const Duration(days: 2)), 713);
    b = sample(now.subtract(const Duration(hours: 1)), 427);
    await repo.saveOfflineOverview(_a.id, a);
    await repo.saveOfflineOverview(_b.id, b);
    now = DateTime.now().toUtc().add(const Duration(seconds: 1));
    initialTouches = vault.touches;
    gateways = 0;
    c =
        AppController(
            repository: repo,
            inventoryClock: () => now,
            gatewayFactory: (_, _) {
              gateways++;
              throw StateError('No network');
            },
          )
          ..profiles = repo.readProfiles()
          ..active = _a
          ..cachedOverview = sample(now, 999);
    nav = GlobalKey<NavigatorState>();
    lock = AppLockController(_Lock());
    await lock.load();
  });
  tearDown(() {
    c.dispose();
    lock.dispose();
  });
  Future<void> open(WidgetTester t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      AppLockScope(
        lock: lock,
        child: MaterialApp(
          navigatorKey: nav,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: ConnectionsPage(controller: c),
        ),
      ),
    );
    final action = find.byKey(const ValueKey('connection-actions-b'));
    await t.scrollUntilVisible(
      action,
      170,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(action);
    await t.pumpAndSettle();
    await t.tap(action);
    await t.pumpAndSettle();
    final command = find.text('Compare with active saved counts');
    await t.ensureVisible(command);
    await t.tap(command);
    await t.pumpAndSettle();
  }

  Future<void> show(WidgetTester t) async {
    final approve = find.text('Show both observations');
    await t.ensureVisible(approve);
    await t.tap(approve);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
  }

  testWidgets(
    'explicit two-profile path shows only both acknowledged counts and dates, without touching connection state',
    (t) async {
      await open(t);
      expect(find.text('Harbor'), findsOneWidget);
      expect(find.text('Ridge'), findsOneWidget);
      expect(find.textContaining('713'), findsNothing);
      expect(find.textContaining('427'), findsNothing);
      await show(t);
      expect(find.text('713'), findsOneWidget);
      expect(find.text('427'), findsOneWidget);
      expect(
        find.textContaining(
          a.fetchedAt.toUtc().toIso8601String().substring(0, 10),
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          b.fetchedAt.toUtc().toIso8601String().substring(0, 10),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('999'), findsNothing);
      expect(find.textContaining('.invalid'), findsNothing);
      expect(find.textContaining('never-render'), findsNothing);
      expect(c.active, _a);
      expect(vault.touches, initialTouches);
      expect(gateways, 0);
      await t.ensureVisible(find.text('713'));
      await t.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Visible workloads. Active: 713. Selected: 427.'),
        findsOneWidget,
      );
      final close = find.widgetWithText(TextButton, 'Close');
      await t.ensureVisible(close);
      await t.tap(close);
      await t.pumpAndSettle();
      expect(find.text('713'), findsNothing);
      expect(find.text('427'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  for (final replaceActive in [false, true]) {
    testWidgets(
      'old pair cannot reveal either side after identical replacement (active=$replaceActive)',
      (t) async {
        await open(t);
        await t.runAsync(
          () => repo.saveOfflineOverview(
            replaceActive ? 'a' : 'b',
            replaceActive ? a : b,
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Show both observations'), findsNothing);
        expect(find.textContaining('713'), findsNothing);
        expect(find.textContaining('427'), findsNothing);
        expect(find.text('Comparison closed'), findsOneWidget);
      },
    );
  }
  testWidgets(
    'ineligible side with disk-only counts does not reveal partial results',
    (t) async {
      repo.retireSavedOfflineCounts('a');
      await open(t);
      expect(find.text('Show both observations'), findsNothing);
      expect(find.textContaining('713'), findsNothing);
      expect(find.textContaining('427'), findsNothing);
      expect(gateways, 0);
      expect(vault.touches, initialTouches);
    },
  );
  testWidgets('cover permanently retires both rows', (t) async {
    await open(t);
    await show(t);
    nav.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Cover'))),
    );
    await t.pumpAndSettle();
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.text('713', skipOffstage: false), findsNothing);
    expect(find.text('427', skipOffstage: false), findsNothing);
    expect(find.text('Comparison closed'), findsOneWidget);
  });
  testWidgets(
    'expiry of older source closes both even if newer one remains eligible',
    (t) async {
      await open(t);
      await show(t);
      now = a.fetchedAt.add(OfflineOverview.maxAge);
      await t.pump(const Duration(seconds: 2));
      expect(find.text('Comparison closed'), findsOneWidget);
      expect(find.text('427', skipOffstage: false), findsNothing);
    },
  );
  test(
    'approval cannot rebind on active change or disclose a partial pair',
    () async {
      final reviewed = c.beginSavedCountsPair(_b)!;
      c.active = _b;
      expect(c.savedCountsPairCurrent(reviewed), isFalse);
      expect(
        await c.readSavedCountsPair(reviewed, routeCurrent: () => true),
        isNull,
      );
      expect(vault.touches, initialTouches);
      expect(gateways, 0);
    },
  );
  test(
    'atomic receipt is consumed once and checks authorization again at delivery',
    () async {
      final first = c.beginSavedCountsPair(_b)!;
      expect(
        (await c.readSavedCountsPair(
          first,
          routeCurrent: () => true,
        ))?.active.totalGuests,
        713,
      );
      expect(
        await c.readSavedCountsPair(first, routeCurrent: () => true),
        isNull,
      );
      final second = c.beginSavedCountsPair(_b)!;
      var checks = 0;
      expect(
        await c.readSavedCountsPair(second, routeCurrent: () => ++checks < 3),
        isNull,
      );
      expect(checks, 3);
      expect(
        await c.readSavedCountsPair(second, routeCurrent: () => true),
        isNull,
      );
    },
  );
  test(
    'stale display roster cannot mask a persisted alias collision or resurrect that review',
    () async {
      final reviewed = c.beginSavedCountsPair(_b)!;
      final prefs = await SharedPreferences.getInstance();
      const key = 'profile_metadata_v1';
      final raw = prefs.getString(key)!;
      final rows = jsonDecode(raw) as List<dynamic>;
      await prefs.setString(
        key,
        jsonEncode([
          ...rows,
          {'id': 'c', 'name': '  RIDGE ', 'endpoint': 'https://c.invalid:8006'},
        ]),
      );
      expect(c.savedCountsPairCurrent(reviewed), isFalse);
      await prefs.setString(key, raw);
      expect(c.savedCountsPairCurrent(reviewed), isFalse);
      expect(c.beginSavedCountsPair(_b), isNotNull);
    },
  );
  testWidgets(
    'opt-out on either displayed source removes both from the accessible tree',
    (t) async {
      await open(t);
      await show(t);
      await t.runAsync(() => repo.setOfflineOverviewEnabled('b', false));
      await t.pumpAndSettle();
      expect(find.text('Comparison closed'), findsOneWidget);
      expect(find.text('713', skipOffstage: false), findsNothing);
      expect(find.text('427', skipOffstage: false), findsNothing);
      expect(gateways, 0);
      expect(vault.touches, initialTouches);
    },
  );
  testWidgets('locking both observations clears the comparison after unlock', (
    t,
  ) async {
    lock.dispose();
    lock = AppLockController(_Lock(enabled: true));
    await lock.load();
    await lock.authenticate(AppLockAction.open);
    await open(t);
    await show(t);
    lock.profileChanged();
    await t.pump();
    expect(find.text('713', skipOffstage: false), findsNothing);
    expect(find.text('427', skipOffstage: false), findsNothing);
    await lock.authenticate(AppLockAction.open);
    await t.pumpAndSettle();
    expect(find.text('Comparison closed'), findsOneWidget);
  });
  testWidgets('background and resume do not recover the pair', (t) async {
    await open(t);
    await show(t);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    await t.pumpAndSettle();
    expect(find.text('Comparison closed'), findsOneWidget);
    expect(find.text('713', skipOffstage: false), findsNothing);
    expect(find.text('427', skipOffstage: false), findsNothing);
  });
  test(
    'different profiles at the same endpoint are not treated as different clusters or merged',
    () async {
      final bSame = ConnectionProfile(
        id: _b.id,
        name: _b.name,
        endpoint: _a.endpoint,
      );
      await repo.update(bSame, credentials);
      await repo.saveOfflineOverview(bSame.id, b);
      now = DateTime.now().toUtc().add(const Duration(seconds: 2));
      c.profiles = repo.readProfiles();
      final scope = c.beginSavedCountsPair(bSame)!;
      final pair = await c.readSavedCountsPair(scope, routeCurrent: () => true);
      expect(pair?.active.totalGuests, 713);
      expect(pair?.selected.totalGuests, 427);
      expect(gateways, 0);
    },
  );
  test(
    'canonical, compatibility and invisible twins are excluded from each roster',
    () async {
      final prefs = await SharedPreferences.getInstance();
      const metadataKey = 'profile_metadata_v1';
      for (final forms in [
        ('Ridge', 'Ri\u200Bdge'),
        ('Ridge', 'Ri\u00ADdge'),
        ('Ridge', 'Ri\uFEFFdge'),
        ('Ridge', 'Ｒｉｄｇｅ'),
        ('Café', 'Cafe\u0301'),
      ]) {
        final target = ConnectionProfile(
          id: _b.id,
          name: forms.$1,
          endpoint: _b.endpoint,
        );
        final twin = ConnectionProfile(
          id: 'third',
          name: forms.$2,
          endpoint: 'https://third.invalid:8006',
        );
        final displayed = [_a, target, twin];
        expect(
          countPairLabelsUnambiguous(
            _a,
            target,
            displayed.map((p) => (id: p.id, name: p.name)),
          ),
          isFalse,
          reason: forms.toString(),
        );
        await prefs.setString(
          metadataKey,
          jsonEncode(displayed.map((p) => p.toJson()).toList()),
        );
        expect(
          repo.savedCountPairRosterCurrent(_a, target),
          isFalse,
          reason: forms.toString(),
        );
        final two = [target, twin];
        expect(
          countPairLabelsUnambiguous(
            target,
            twin,
            two.map((p) => (id: p.id, name: p.name)),
          ),
          isFalse,
        );
        await prefs.setString(
          metadataKey,
          jsonEncode(two.map((p) => p.toJson()).toList()),
        );
        expect(repo.savedCountPairRosterCurrent(target, twin), isFalse);
      }
      final aHindi = ConnectionProfile(
        id: _a.id,
        name: 'परीक्षण',
        endpoint: _a.endpoint,
      );
      final bHindi = ConnectionProfile(
        id: _b.id,
        name: 'सर्वर',
        endpoint: _b.endpoint,
      );
      final distinct = [aHindi, bHindi];
      expect(
        countPairLabelsUnambiguous(
          aHindi,
          bHindi,
          distinct.map((p) => (id: p.id, name: p.name)),
        ),
        isTrue,
      );
      await prefs.setString(
        metadataKey,
        jsonEncode(distinct.map((p) => p.toJson()).toList()),
      );
      expect(repo.savedCountPairRosterCurrent(aHindi, bHindi), isTrue);
    },
  );
  test(
    'pair roster boundary is all-or-nothing, including persisted rows invisible to the chooser',
    () async {
      final peers = [
        for (var i = 0; i < 127; i++)
          ConnectionProfile(
            id: 'peer-$i',
            name: 'Peer $i',
            endpoint: 'https://peer.invalid:8006',
          ),
      ];
      final small = [_a, _b, ...peers.take(126)],
          large = [...small, peers.last];
      final prefs = await SharedPreferences.getInstance();
      const key = 'profile_metadata_v1';
      await prefs.setString(
        key,
        jsonEncode(small.map((p) => p.toJson()).toList()),
      );
      c.profiles = small;
      expect(c.beginSavedCountsPair(_b), isNotNull);
      c.profiles = large;
      expect(c.beginSavedCountsPair(_b), isNull);
      c.profiles = small;
      await prefs.setString(
        key,
        jsonEncode([...small.map((p) => p.toJson()), null]),
      );
      expect(c.beginSavedCountsPair(_b), isNull);
      final long = [
        _a,
        _b,
        ...List.generate(
          40,
          (i) => ConnectionProfile(
            id: 'n$i',
            name: '${'名' * 110}$i',
            endpoint: 'https://n.invalid:8006',
          ),
        ),
      ];
      expect(
        countPairLabelsUnambiguous(
          _a,
          _b,
          long.map((p) => (id: p.id, name: p.name)),
        ),
        isFalse,
      );
    },
  );
  test(
    'target not unique in the displayed roster, ambiguous aliases or wrong active config cannot create a pair',
    () {
      c.profiles = [_b, _a, _b];
      expect(c.beginSavedCountsPair(_b), isNull);
      c.profiles = [
        _a,
        _b,
        const ConnectionProfile(
          id: 'c',
          name: ' rIdGe ',
          endpoint: 'https://c.invalid:8006',
        ),
      ];
      expect(c.beginSavedCountsPair(_b), isNull);
      c.profiles = repo.readProfiles();
      c.active = const ConnectionProfile(
        id: 'a',
        name: 'Renamed',
        endpoint: 'https://a.invalid:8006',
      );
      expect(c.beginSavedCountsPair(_b), isNull);
    },
  );
}
