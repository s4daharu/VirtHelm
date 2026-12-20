import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/core/node_certificates.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/node_page.dart';

const profile = ConnectionProfile(
  id: 'fixture',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const credentials = ApiCredentials(
  tokenId: 'fixture@pve!read',
  secret: 'synthetic',
);

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => credentials;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _Lock implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      AppLockProof.verified;
  @override
  Future<void> commitPolicy(AppLockAction action) async {}
}

final class _Gateway implements PveGateway, NodeCertificatesGateway {
  DateTime now = DateTime.utc(2026, 12, 19, 8);
  late DateTime fetchedAt = now;
  List<String> extra = [];
  String primary = 'alpha';
  final calls = <String>[];
  Completer<NodeCertificates>? gate;
  bool denied = false, partial = false;
  @override
  Future<String> version() async => '9.2.0';
  @override
  Future<Inventory> inventory() async => Inventory.fromResources([
    for (final name in [primary, 'beta', 'charlie', ...extra])
      {'type': 'node', 'node': name, 'status': 'online'},
    {'type': 'node', 'node': 'other', 'status': 'offline'},
  ], fetchedAt: fetchedAt);
  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection(values: const []);
  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: const []);
  @override
  Future<NodeCertificates> nodeCertificates(String node) async {
    calls.add(node);
    if (denied) throw const PveFailure('private detail', status: 403);
    if (gate != null) return gate!.future;
    return report(node);
  }

  NodeCertificates report(String n) => NodeCertificates.fromRows([
    {
      'filename': 'pve-ssl.pem',
      'notbefore': 1700000000,
      'notafter': 1797926400,
    },
    {'filename': 'pve-root-ca.pem', 'notafter': 1810000000},
    {'filename': 'pveproxy-ssl.pem'},
    if (partial) null,
  ]);
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected ${invocation.memberName}');
}

Future<AppController> _make(_Gateway g) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  if (repo.readProfiles().isEmpty) await repo.save(profile, credentials);
  final c = AppController(
    repository: repo,
    gatewayFactory: (_, _) => g,
    inventoryClock: () => g.now,
  );
  await c.initialize();
  return c;
}

Widget node(AppController c, {String target = 'alpha'}) => NodePage(
  controller: c,
  node: c.inventory!.nodes.firstWhere((n) => n.name == target),
  profileId: c.active!.id,
  generation: c.connectionGeneration,
);
Future<void> mount(
  WidgetTester t,
  AppController c, {
  GlobalKey<NavigatorState>? nav,
  ValueNotifier<AppController?>? launcher,
  bool large = false,
  bool launchPage = true,
  String target = 'alpha',
  AppLockController? lock,
}) async {
  if (large) {
    t.view.physicalSize = const Size(320, 840);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }
  await t.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      builder: (ctx, child) {
        final content = MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
          child: child!,
        );
        return lock == null
            ? content
            : AppLockScope(lock: lock, child: content);
      },
      home: launcher == null
          ? node(c, target: target)
          : ValueListenableBuilder<AppController?>(
              valueListenable: launcher,
              builder: (_, x, _) =>
                  x == null ? const Scaffold() : node(x, target: target),
            ),
    ),
  );
  await t.pumpAndSettle();
  final menu = find.byKey(const Key('node-section-menu'));
  if (menu.evaluate().isNotEmpty) {
    await t.tap(menu);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('node-section-2')));
  } else {
    await t.tap(find.byKey(const Key('node-inspect-tab')));
  }
  await t.pumpAndSettle();
  final launch = find.byKey(const Key('open-node-certificates'));
  await t.scrollUntilVisible(
    launch.hitTestable(),
    120,
    scrollable: find.descendant(
      of: find.byKey(const Key('node-inspect-list')),
      matching: find.byType(Scrollable),
    ),
  );
  if (!launchPage) return;
  await t.tap(launch);
  await t.pumpAndSettle();
}

Finder get review =>
    find.widgetWithText(OutlinedButton, 'Review expiry window');
VoidCallback reload(WidgetTester t) => t
    .widget<IconButton>(
      find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == 'Reload node certificates',
      ),
    )
    .onPressed!;
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'choose a window from the current node read without another request',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c, large: true);
        expect(g.calls, ['alpha']);
        expect(review, findsOneWidget);
        await t.ensureVisible(review);
        await t.tap(review);
        await t.pumpAndSettle();
        expect(find.text('Certificate expiry window'), findsOneWidget);
        expect(find.textContaining('2026-12-19 08:00:00 UTC'), findsOneWidget);
        final seven = find.widgetWithText(ChoiceChip, '7 days');
        await t.scrollUntilVisible(
          seven.hitTestable(),
          100,
          scrollable: find.byType(Scrollable).last,
        );
        await t.tap(seven);
        await t.pumpAndSettle();
        expect(find.textContaining('2026-12-26 08:00:00 UTC'), findsOneWidget);
        final month = find.widgetWithText(ChoiceChip, '30 days');
        await t.ensureVisible(month);
        await t.tap(month);
        await t.pumpAndSettle();
        expect(find.textContaining('2027-01-18 08:00:00 UTC'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(review, findsOneWidget);
        expect(g.calls, ['alpha']);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  for (final ev in [
    'cover',
    'tab',
    'owner',
    'refresh',
    'foreground',
    'lock',
    'expiry',
    'clock',
    'denial',
    'partial',
  ]) {
    testWidgets(
      'certificate window rejects interrupted or incomplete read: $ev',
      (t) async {
        final g = _Gateway();
        if (ev == 'expiry') {
          g.fetchedAt = g.now.subtract(const Duration(seconds: 90));
        }
        final c = await _make(g);
        final launcher = ValueNotifier<AppController?>(c),
            nav = GlobalKey<NavigatorState>();
        final lock = AppLockController(_Lock());
        await lock.load();
        await lock.authenticate(AppLockAction.open);
        try {
          await mount(
            t,
            c,
            launcher: launcher,
            nav: nav,
            lock: lock,
            launchPage: false,
          );
          final start = find.byKey(const Key('open-node-certificates'));
          final tab = DefaultTabController.of(t.element(start));
          await t.tap(start);
          await t.pumpAndSettle();
          final heldReview = t.widget<OutlinedButton>(review).onPressed!;
          final heldReload = reload(t);
          final gate = g.gate = Completer<NodeCertificates>();
          heldReload();
          switch (ev) {
            case 'tab':
              tab.index = 0;
              tab.index = 2;
            case 'cover':
              unawaited(
                nav.currentState!.push<void>(
                  MaterialPageRoute(builder: (_) => const Scaffold()),
                ),
              );
              nav.currentState!.pop();
            case 'owner':
              launcher.value = null;
              await t.pump();
            case 'refresh':
              await c.refresh();
            case 'foreground':
              c.setForeground(false);
              c.setForeground(true);
            case 'lock':
              lock.profileChanged();
              await lock.authenticate(AppLockAction.open);
            case 'expiry':
              await t.pump(const Duration(seconds: 31));
            case 'clock':
              g.now = g.now.subtract(const Duration(seconds: 1));
            case 'denial':
              gate.completeError(const PveFailure('secret', status: 403));
            case 'partial':
              g.partial = true;
          }
          if (!gate.isCompleted) gate.complete(g.report('alpha'));
          await t.pumpAndSettle();
          heldReview();
          heldReload();
          await t.pumpAndSettle();
          expect(find.text('Certificate expiry window'), findsNothing);
          expect(review, findsNothing);
          expect(g.calls, ['alpha', 'alpha']);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          launcher.dispose();
          lock.dispose();
          c.dispose();
        }
      },
    );
  }
  testWidgets(
    'same-frame cover revokes open review and stale window buttons until fresh read',
    (t) async {
      final g = _Gateway(),
          c = await _make(g),
          nav = GlobalKey<NavigatorState>();
      try {
        await mount(t, c, nav: nav);
        await t.tap(review);
        await t.pumpAndSettle();
        final sel = t
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '90 days'))
            .onSelected!;
        unawaited(
          nav.currentState!.push<void>(
            MaterialPageRoute(builder: (_) => const Scaffold()),
          ),
        );
        nav.currentState!.pop();
        await t.pumpAndSettle();
        sel(true);
        await t.pumpAndSettle();
        expect(find.text('Certificate expiry window'), findsNothing);
        expect(review, findsNothing);
        expect(g.calls, ['alpha']);
        reload(t)();
        await t.pumpAndSettle();
        expect(review, findsOneWidget);
        expect(g.calls, ['alpha', 'alpha']);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  for (final alias in ['ALPHA', 'al\u200bpha']) {
    testWidgets(
      'aliased node ($alias) preserves ordinary certificate rows without derived review',
      (t) async {
        final g = _Gateway()..extra = [alias], c = await _make(g);
        try {
          await mount(t, c);
          expect(find.text('Node certificate'), findsOneWidget);
          expect(review, findsNothing);
          expect(g.calls, ['alpha']);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          c.dispose();
        }
      },
    );
  }
  testWidgets(
    'expiry worksheet is anchored to completion and does not survive evidence expiry',
    (t) async {
      final g = _Gateway();
      g.fetchedAt = g.now.subtract(const Duration(seconds: 90));
      final c = await _make(g);
      try {
        await mount(t, c);
        final gate = g.gate = Completer<NodeCertificates>();
        reload(t)();
        g.now = g.now.add(const Duration(seconds: 10));
        gate.complete(g.report('alpha'));
        await t.pumpAndSettle();
        await t.tap(review);
        await t.pumpAndSettle();
        expect(
          find.text('Read accepted: 2026-12-19 08:00:10 UTC'),
          findsOneWidget,
        );
        final held = t
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '90 days'))
            .onSelected!;
        await t.pump(const Duration(seconds: 31));
        await t.pumpAndSettle();
        held(true);
        await t.pumpAndSettle();
        expect(find.text('Certificate expiry window'), findsNothing);
        expect(review, findsNothing);
        expect(g.calls, ['alpha', 'alpha']);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
}
