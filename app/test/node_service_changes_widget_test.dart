import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/core/node_services.dart';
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

final class _Gateway implements PveGateway, NodeServicesGateway {
  DateTime now = DateTime.utc(2026, 12, 19, 8);
  late DateTime fetchedAt = now;
  List<String> extra = [];
  String primary = 'alpha';
  int batch = 0;
  final calls = <String>[];
  Completer<NodeServices>? gate;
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
  Future<NodeServices> nodeServices(String node) async {
    calls.add(node);
    if (denied) throw const PveFailure('private detail', status: 403);
    if (gate != null) return gate!.future;
    return report(node);
  }

  NodeServices report(String n) => NodeServices.fromRows([
    {
      'service': 'pveproxy',
      'active-state': batch == 0 ? 'active' : 'failed',
      'state': batch == 0 ? 'running' : 'exited',
      'unit-state': batch == 0 ? 'enabled' : 'static',
    },
    if (batch == 0) {'service': 'earlier-only', 'active-state': 'inactive'},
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
  final launch = find.byKey(const Key('open-node-services'));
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

Finder get review => find.byKey(const Key('review-service-changes'));
VoidCallback reload(WidgetTester t) => t
    .widget<IconButton>(
      find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == 'Reload node services',
      ),
    )
    .onPressed!;
void _advance(_Gateway g) {
  g.batch++;
  g.now = g.now.add(const Duration(seconds: 3));
}

Future<void> inspect(WidgetTester t) async {
  await t.ensureVisible(review);
  await t.tap(review);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'real 320dp/200% route compares two existing reads without extra service calls',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c, large: true);
        expect(g.calls, ['alpha']);
        expect(review, findsNothing);
        _advance(g);
        reload(t)();
        await t.pumpAndSettle();
        await inspect(t);
        expect(find.textContaining('08:00:00'), findsOneWidget);
        expect(find.textContaining('08:00:03'), findsOneWidget);
        final field = find.text('Activity: Active → Failed');
        await t.scrollUntilVisible(field, 160);
        expect(field, findsOneWidget);
        expect(find.text('Execution: Running → Exited'), findsOneWidget);
        expect(find.text('Boot setting: Enabled → Static'), findsOneWidget);
        await t.scrollUntilVisible(
          find.text('Not reported in the later list.'),
          130,
        );
        expect(g.calls, ['alpha', 'alpha']);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets(
    'held inspector launch cannot read from another tab or another detail owner',
    (t) async {
      final g = _Gateway(), c = await _make(g), other = await _make(_Gateway());
      final launcher = ValueNotifier<AppController?>(c);
      try {
        await mount(t, c, launcher: launcher, launchPage: false);
        final launch = t
            .widget<ListTile>(find.byKey(const Key('open-node-services')))
            .onTap!;
        final tab = DefaultTabController.of(
          t.element(find.byKey(const Key('open-node-services'))),
        );
        tab.animateTo(0);
        launch();
        await t.pumpAndSettle();
        expect(g.calls, isEmpty);
        tab.animateTo(2);
        await t.pumpAndSettle();
        launcher.value = other;
        await t.pumpAndSettle();
        launch();
        await t.pumpAndSettle();
        expect(g.calls, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        launcher.dispose();
        c.dispose();
        other.dispose();
      }
    },
  );
  testWidgets(
    'underlying Inspect departure and instant return retire pending reload and held actions',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c, launchPage: false);
        final launch = find.byKey(const Key('open-node-services'));
        final tab = DefaultTabController.of(t.element(launch));
        await t.tap(launch);
        await t.pumpAndSettle();
        final held = reload(t);
        final gate = g.gate = Completer<NodeServices>();
        _advance(g);
        held();
        tab.index = 0;
        tab.index = 2;
        gate.complete(g.report('alpha'));
        await t.pumpAndSettle();
        expect(
          find.textContaining('This node is no longer current.'),
          findsOneWidget,
        );
        expect(review, findsNothing);
        expect(find.text('pveproxy'), findsNothing);
        held();
        expect(g.calls, ['alpha', 'alpha']);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  testWidgets('Android system Back closes the comparison before Services', (
    t,
  ) async {
    final g = _Gateway(), c = await _make(g);
    try {
      await mount(t, c);
      _advance(g);
      reload(t)();
      await t.pumpAndSettle();
      await inspect(t);
      expect(find.text('Service changes'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Service changes'), findsNothing);
      expect(find.text('Node services'), findsOneWidget);
      expect(review, findsOneWidget);
      expect(g.calls, ['alpha', 'alpha']);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Node services'), findsNothing);
      expect(find.byKey(const Key('open-node-services')), findsOneWidget);
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    }
  });
  testWidgets(
    'open review retires at the inventory deadline with frozen wall clock',
    (t) async {
      final g = _Gateway();
      g.fetchedAt = g.now.subtract(const Duration(seconds: 90));
      final c = await _make(g);
      try {
        await mount(t, c);
        _advance(g);
        reload(t)();
        await t.pumpAndSettle();
        await inspect(t);
        expect(find.text('Service changes'), findsOneWidget);
        await t.pump(const Duration(seconds: 31));
        await t.pumpAndSettle();
        expect(find.text('Service changes'), findsNothing);
        expect(find.textContaining('Earlier read:'), findsNothing);
        expect(g.calls, ['alpha', 'alpha']);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  for (final target in [
    'localhost',
    'LocalHost',
    'Unknown',
    'old.node',
    'old_node',
  ]) {
    testWidgets(
      'legacy Services list is preserved but cannot be compared for $target',
      (t) async {
        final g = _Gateway()..primary = target;
        final c = await _make(g);
        try {
          await mount(t, c, target: target);
          expect(find.text('pveproxy'), findsOneWidget);
          expect(
            find.text('Reload to compare two reads of this node.'),
            findsNothing,
          );
          _advance(g);
          reload(t)();
          await t.pumpAndSettle();
          expect(find.text('pveproxy'), findsOneWidget);
          expect(review, findsNothing);
          expect(g.calls, [target, target]);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          c.dispose();
        }
      },
    );
  }
  testWidgets('ambiguous node aliases cannot supply comparable receipts', (
    t,
  ) async {
    final g = _Gateway()..extra = ['ALPHA'];
    final c = await _make(g);
    try {
      await mount(t, c);
      _advance(g);
      reload(t)();
      await t.pumpAndSettle();
      expect(review, findsNothing);
      expect(g.calls, ['alpha', 'alpha']);
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    }
  });
  for (final ev in [
    'cover',
    'owner',
    'refresh',
    'foreground',
    'frozen',
    'lock',
    'clock',
  ]) {
    testWidgets('pending service comparison and held reload retired on $ev', (
      t,
    ) async {
      final g = _Gateway();
      if (ev == 'frozen') {
        g.fetchedAt = g.now.subtract(const Duration(seconds: 90));
      }
      final c = await _make(g), other = await _make(_Gateway());
      final launcher = ValueNotifier<AppController?>(c),
          nav = GlobalKey<NavigatorState>();
      final lock = AppLockController(_Lock());
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      try {
        await mount(t, c, launcher: launcher, nav: nav, lock: lock);
        _advance(g);
        final gate = g.gate = Completer<NodeServices>();
        final saved = reload(t);
        saved();
        saved();
        expect(g.calls, ['alpha', 'alpha']);
        switch (ev) {
          case 'cover':
            unawaited(
              nav.currentState!.push<void>(
                MaterialPageRoute(builder: (_) => const Scaffold()),
              ),
            );
            nav.currentState!.pop();
          case 'owner':
            launcher.value = other;
            await t.pump();
          case 'refresh':
            await c.refresh();
          case 'foreground':
            c.setForeground(false);
          case 'frozen':
            await t.pump(const Duration(seconds: 31));
          case 'lock':
            lock.profileChanged();
            await lock.authenticate(AppLockAction.open);
          case 'clock':
            g.now = g.now.subtract(const Duration(seconds: 1));
        }
        gate.complete(g.report('alpha'));
        await t.pumpAndSettle();
        expect(review, findsNothing);
        saved();
        expect(g.calls, ['alpha', 'alpha']);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        launcher.dispose();
        lock.dispose();
        c.dispose();
        other.dispose();
      }
    });
  }
  testWidgets(
    'partial, permission denial and failed reads discard both the pair and comparison eligibility',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c);
        _advance(g);
        reload(t)();
        await t.pumpAndSettle();
        expect(review, findsOneWidget);
        g.partial = true;
        _advance(g);
        reload(t)();
        await t.pumpAndSettle();
        expect(review, findsNothing);
        g.partial = false;
        _advance(g);
        reload(t)();
        await t.pumpAndSettle();
        expect(review, findsNothing);
        g.denied = true;
        _advance(g);
        reload(t)();
        await t.pumpAndSettle();
        expect(find.textContaining('Permission denied'), findsOneWidget);
        expect(find.textContaining('private detail'), findsNothing);
        g.denied = false;
        _advance(g);
        reload(t)();
        await t.pumpAndSettle();
        expect(review, findsNothing);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
}
