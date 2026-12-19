import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/connection_site_groups.dart';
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

class _ConsentPrefs implements SharedPreferences {
  _ConsentPrefs(this.delegate);
  final SharedPreferences delegate;
  final started = Completer<void>();
  final acknowledged = Completer<bool>();
  static const consentKey = 'offline_counts_enabled_v1:a';
  @override
  Object? get(String key) => delegate.get(key);
  @override
  Future<bool> setString(String key, String value) =>
      delegate.setString(key, value);
  @override
  Future<bool> remove(String key) => delegate.remove(key);
  @override
  Future<bool> setBool(String key, bool value) async {
    // Legacy SharedPreferences publishes a cache value before platform
    // acknowledgement. The other owner observes the same optimistic cache.
    final result = await delegate.setBool(key, value);
    if (key != consentKey || started.isCompleted) return result;
    started.complete();
    return acknowledged.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends ProfileRepository {
  _Repository(super.prefs, super.vault, {super.countPreviewElapsed});
  int reads = 0;
  Completer<void>? pause;
  @override
  Future<OfflineOverview?> readReviewedOfflineCounts(
    SavedOfflineCountsReview review, {
    required DateTime Function() now,
    required bool Function() authorize,
  }) async {
    reads++;
    final pending = pause;
    if (pending != null) await pending.future;
    return super.readReviewedOfflineCounts(
      review,
      now: now,
      authorize: authorize,
    );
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
  late _Repository repo;
  late SharedPreferences prefs;
  late Duration elapsed;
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
    elapsed = Duration.zero;
    prefs = await SharedPreferences.getInstance();
    repo = _Repository(prefs, vault, countPreviewElapsed: () => elapsed);
    await repo.save(_a, credentials);
    await repo.save(_b, credentials);
    await repo.setOfflineOverviewEnabled(_a.id, true);
    await repo.setOfflineOverviewEnabled(_b.id, true);
    for (final p in [_a, _b]) {
      expect(
        await repo.changeSiteGroup(
          p,
          'North',
          expectedConfiguration: repo.offlineCacheScope(p.id),
          expectedRevision: repo.siteGroupRevision,
          authorize: () => true,
        ),
        SiteGroupChange.saved,
      );
    }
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
  late ValueNotifier<AppController?> owner;
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    owner = ValueNotifier(c);
    addTearDown(owner.dispose);
    await t.pumpWidget(
      AppLockScope(
        lock: lock,
        child: MaterialApp(
          navigatorKey: nav,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: ValueListenableBuilder(
            valueListenable: owner,
            builder: (ctx, ctrl, _) => ctrl == null
                ? const SizedBox()
                : ConnectionsPage(controller: ctrl),
          ),
        ),
      ),
    );
    await tap(t, find.byKey(const Key('site-group-filter')));
    await tap(t, find.text('Site: North').last);
    final f = find.text('Site overview');
    expect(f, findsOneWidget);
    await tap(t, f);
  }

  Future<void> reveal(WidgetTester t, String id) async {
    final f = find.byKey(ValueKey('site-show-$id'));
    await t.scrollUntilVisible(
      f,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(t, f);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
  }

  testWidgets(
    'selected site shows two explicitly revealed confirmed samples without activating or contacting profiles',
    (t) async {
      await open(t);
      expect(repo.reads, 0);
      expect(find.textContaining('713'), findsNothing);
      expect(find.textContaining('427'), findsNothing);
      await reveal(t, 'a');
      expect(find.textContaining('Visible workloads: 713'), findsOneWidget);
      expect(find.text('Age at reveal: 2 days'), findsOneWidget);
      expect(repo.reads, 1);
      expect(find.textContaining('427'), findsNothing);
      expect(
        find.textContaining(a.fetchedAt.toIso8601String().split('T').first),
        findsOneWidget,
      );
      await reveal(t, 'b');
      expect(find.textContaining('Visible workloads: 427'), findsOneWidget);
      expect(repo.reads, 2);
      expect(
        find.textContaining(b.fetchedAt.toIso8601String().split('T').first),
        findsOneWidget,
      );
      expect(find.textContaining('999'), findsNothing);
      expect(find.textContaining('.invalid'), findsNothing);
      expect(c.active, _a);
      expect(gateways, 0);
      expect(vault.touches, initialTouches);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'opt out and missing same-run evidence are independent, with no fallback',
    (t) async {
      await t.runAsync(() => repo.setOfflineOverviewEnabled('b', false));
      final fresh = ProfileRepository(prefs, vault);
      final newOwner =
          AppController(
              repository: fresh,
              gatewayFactory: (_, _) => throw StateError('no server'),
            )
            ..profiles = fresh.readProfiles()
            ..active = _a
            ..cachedOverview = sample(now, 999);
      c.dispose();
      c = newOwner;
      await open(t);
      expect(find.byKey(const ValueKey('site-show-b')), findsNothing);
      await reveal(t, 'a');
      expect(
        find.textContaining('No eligible saved observation'),
        findsOneWidget,
      );
      await t.scrollUntilVisible(
        find.text('Saved counts are turned off.'),
        100,
      );
      expect(find.text('Saved counts are turned off.'), findsOneWidget);
      expect(find.textContaining('999'), findsNothing);
      expect(find.textContaining('713'), findsNothing);
      expect(vault.touches, initialTouches);
    },
  );

  testWidgets(
    'second repository group edit retires a revealed board without waiting for a timer',
    (t) async {
      await open(t);
      await reveal(t, 'a');
      final other = ProfileRepository(prefs, vault);
      expect(
        await t.runAsync(
          () => other.changeSiteGroup(
            _a,
            'South',
            expectedConfiguration: other.offlineCacheScope('a'),
            expectedRevision: other.siteGroupRevision,
            authorize: () => true,
          ),
        ),
        SiteGroupChange.saved,
      );
      await t.pump();
      expect(find.textContaining('Overview closed.'), findsOneWidget);
      expect(find.textContaining('713'), findsNothing);
    },
  );

  testWidgets(
    'another owner rewriting identical bytes retires original same-run evidence',
    (t) async {
      await open(t);
      await reveal(t, 'a');
      final other = ProfileRepository(prefs, vault);
      await t.runAsync(() => other.saveOfflineOverview('a', a));
      await t.pump();
      expect(find.textContaining('Overview closed.'), findsOneWidget);
      expect(find.textContaining('713'), findsNothing);
      final again = c.beginSiteOverview('North')!;
      final source = again.members.singleWhere((p) => p.id == _a.id);
      expect(c.beginSiteMemberCounts(again, source), isNull);
    },
  );

  testWidgets(
    'queued read cannot publish after its Connections source is removed',
    (t) async {
      await open(t);
      final gate = repo.pause = Completer<void>();
      await reveal(t, 'a');
      expect(find.text('Checking…'), findsOneWidget);
      owner.value = null;
      await t.pump();
      owner.value = c;
      await t.pump();
      gate.complete();
      await t.pumpAndSettle();
      expect(find.textContaining('713'), findsNothing);
      expect(find.textContaining('Overview closed.'), findsOneWidget);
      expect(vault.touches, initialTouches);
    },
  );

  for (final reason in [
    'expiry',
    'wall expiry',
    'clock rollback',
    'lock',
    'foreground',
    'cover',
    'consent',
    'new sample',
  ]) {
    testWidgets('revealed board seals permanently on $reason', (t) async {
      if (reason == 'lock') {
        lock.dispose();
        lock = AppLockController(_Lock(enabled: true));
        lock.lifecycle(AppLifecycleState.resumed);
        await t.runAsync(() async {
          await lock.load();
          await lock.authenticate(AppLockAction.open);
        });
        expect(lock.accessible, isTrue);
      }
      await open(t);
      await reveal(t, 'a');
      switch (reason) {
        case 'expiry':
          elapsed = const Duration(days: 8);
          await t.pump(const Duration(seconds: 1));
        case 'wall expiry':
          now = now.add(const Duration(days: 8));
          await t.pump(const Duration(seconds: 1));
        case 'clock rollback':
          now = now.subtract(const Duration(seconds: 2));
          await t.pump(const Duration(seconds: 1));
        case 'lock':
          lock.profileChanged();
          expect(lock.accessible, isFalse);
        case 'foreground':
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        case 'cover':
          nav.currentState!.push(
            MaterialPageRoute<void>(builder: (_) => const SizedBox()),
          );
          await t.pumpAndSettle();
          nav.currentState!.pop();
          await t.pumpAndSettle();
        case 'consent':
          await t.runAsync(() => repo.setOfflineOverviewEnabled('a', false));
          await t.runAsync(() => repo.setOfflineOverviewEnabled('a', true));
        case 'new sample':
          await t.runAsync(
            () => repo.saveOfflineOverview(
              'a',
              sample(DateTime.now().toUtc(), 508),
            ),
          );
      }
      await t.pump();
      expect(find.textContaining('Overview closed.'), findsOneWidget);
      expect(find.textContaining('713'), findsNothing);
      expect(find.textContaining('508'), findsNothing);
      expect(vault.touches, initialTouches);
    });
  }

  for (final accepted in [true, false]) {
    test(
      'another owner cannot stamp a read while enable is pending or after failure (ack=$accepted)',
      () async {
        await repo.setOfflineOverviewEnabled('a', false);
        final controlled = _ConsentPrefs(prefs);
        final initiator = ProfileRepository(controlled, vault);
        final peer = ProfileRepository(controlled, vault);
        final peerController = AppController(repository: peer)
          ..profiles = peer.readProfiles();
        addTearDown(peerController.dispose);
        final site = peerController.beginSiteOverview('North')!;
        final source = site.members.singleWhere((p) => p.id == _a.id);
        final enable = initiator.setOfflineOverviewEnabled('a', true);
        final checked = accepted
            ? enable
            : expectLater(enable, throwsStateError);
        try {
          await controlled.started.future;
          final key = 'offline_counts_v1:a';
          expect(
            peer.offlineOverviewEnabled('a'),
            isTrue,
            reason:
                'optimistic cache is intentionally visible to the original Home code',
          );
          final pendingConsent = peerController.siteCountConsent(_a);
          await peer.saveOfflineOverview('a', a);
          expect(
            prefs.get(key),
            isNotNull,
            reason: 'previous snapshot-storage behavior is unchanged',
          );
          final early = peerController.beginSiteMemberCounts(site, source);
          final legacyReview = peer.reviewSavedOfflineCounts(_a, now: now);
          controlled.acknowledged.complete(accepted);
          await checked;
          expect(pendingConsent, isNull);
          expect(early, isNull);
          expect(
            legacyReview,
            isNull,
            reason: 'the unconfirmed write cannot mint any review witness',
          );
          expect(
            peerController.beginSiteMemberCounts(site, source),
            isNull,
            reason: 'a pending save cannot gain authority retroactively',
          );
          if (!accepted) {
            expect(peerController.siteCountConsent(_a), isNull);
            await peer.saveOfflineOverview('a', a);
            expect(peerController.beginSiteMemberCounts(site, source), isNull);
            await peer.setOfflineOverviewEnabled('a', true);
          }
          expect(peerController.siteCountConsent(_a), isTrue);
          await peer.saveOfflineOverview('a', a);
          expect(peerController.beginSiteMemberCounts(site, source), isNotNull);
        } finally {
          if (!controlled.acknowledged.isCompleted) {
            controlled.acknowledged.complete(accepted);
            await checked;
          }
        }
      },
    );
  }

  test(
    'overlapping opposite writes cannot guess which consent is durable',
    () async {
      await repo.setOfflineOverviewEnabled('a', false);
      final controlled = _ConsentPrefs(prefs);
      final aOwner = ProfileRepository(controlled, vault);
      final bOwner = ProfileRepository(controlled, vault);
      final enable = aOwner.setOfflineOverviewEnabled('a', true);
      try {
        await controlled.started.future;
        expect(bOwner.offlineOverviewEnabled('a'), isTrue);
        await bOwner.setOfflineOverviewEnabled('a', false);
        expect(bOwner.offlineOverviewEnabled('a'), isFalse);
        expect(aOwner.confirmedOverviewConsent('a'), isNull);
        expect(
          bOwner.confirmedOverviewConsent('b'),
          isTrue,
          reason: 'uncertainty is per exact profile',
        );
        controlled.acknowledged.complete(true);
        await enable;
        expect(aOwner.confirmedOverviewConsent('a'), isNull);
        expect(bOwner.confirmedOverviewConsent('a'), isNull);
        await bOwner.setOfflineOverviewEnabled('a', false);
        expect(aOwner.confirmedOverviewConsent('a'), isFalse);
        expect(bOwner.confirmedOverviewConsent('a'), isFalse);
      } finally {
        if (!controlled.acknowledged.isCompleted) {
          controlled.acknowledged.complete(true);
          await enable;
        }
      }
    },
  );

  test(
    'an incomplete controller roster cannot keep a previously accepted view alive',
    () async {
      expect(
        await repo.changeSiteGroup(
          _b,
          'South',
          expectedConfiguration: repo.offlineCacheScope('b'),
          expectedRevision: repo.siteGroupRevision,
          authorize: () => true,
        ),
        SiteGroupChange.saved,
      );
      final h = c.beginSiteOverview('North')!;
      expect(c.siteOverviewCurrent(h), isTrue);
      c.profiles = [_a];
      expect(c.siteOverviewCurrent(h), isFalse);
      c.profiles = repo.readProfiles();
      expect(c.siteOverviewCurrent(h), isFalse);
    },
  );

  test(
    'board roster rejects partial, ambiguous, over-limit and wrongly bound labels',
    () {
      Map<String, dynamic> row(ConnectionProfile p, String site) => {
        ...p.toJson(),
        ConnectionSiteRoster.labelKey: ConnectionSiteRoster.annotation(p, site),
      };
      List<ConnectionProfile>? members(
        List<Object?> rows,
        List<ConnectionProfile> ps,
      ) => ConnectionSiteRoster.read(
        jsonEncode(rows),
      ).overviewMembers('North', ps);
      final ra = row(_a, 'North'), rb = row(_b, 'North');
      expect(members([ra, rb], [_a, _b]), [_a, _b]);
      expect(members([ra, rb], [_a]), isNull);
      expect(members([ra, rb], [_a, _a]), isNull);
      expect(members([ra, rb, ra], [_a, _b]), isNull);
      expect(members([ra, rb, null], [_a, _b]), isNull);
      expect(members([ra, row(_b, 'Ｎｏｒｔｈ')], [_a, _b]), isNull);
      expect(
        members(
          [
            ra,
            {...rb, 'localSiteGroup': ra['localSiteGroup']},
          ],
          [_a, _b],
        ),
        isNull,
      );
      const alias = ConnectionProfile(
        id: 'c',
        name: 'Ｈａｒｂｏｒ',
        endpoint: 'https://c.invalid:8006',
      );
      expect(members([ra, row(alias, 'North')], [_a, alias]), isNull);
      final ps = List.generate(
        129,
        (i) => ConnectionProfile(
          id: 'p$i',
          name: 'Test $i',
          endpoint: 'https://x.invalid:8006',
        ),
      );
      expect(
        members([
          for (final p in ps.take(16)) row(p, 'North'),
        ], ps.take(16).toList()),
        hasLength(16),
      );
      expect(
        members([
          for (final p in ps.take(17)) row(p, 'North'),
        ], ps.take(17).toList()),
        isNull,
      );
      expect(
        members([
          row(ps.first, 'North'),
          for (final p in ps.skip(1)) row(p, 'Other'),
        ], ps),
        isNull,
      );
    },
  );
}
