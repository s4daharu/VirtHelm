import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/core/node_versions.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/node_versions_page.dart';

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

final class _Gateway implements PveGateway, NodeVersionsGateway {
  DateTime now = DateTime.utc(2026, 12, 19, 8);
  late DateTime fetchedAt = now;
  List<String> extra = [];
  int extraPackages = 0;
  final calls = <String>[];
  Completer<NodeVersions>? gate;
  bool denied = false, partial = false;
  @override
  Future<String> version() async => '9.2.0';
  @override
  Future<Inventory> inventory() async => Inventory.fromResources([
    for (final name in ['alpha', 'beta', 'charlie', ...extra])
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
  Future<NodeVersions> nodeVersions(String node) async {
    calls.add(node);
    if (denied) throw const PveFailure('private detail', status: 403);
    if (gate != null) return gate!.future;
    return report(node);
  }

  NodeVersions report(String n) => NodeVersions.fromRows([
    {
      'Package': 'pve-manager',
      'CurrentState': 'Installed',
      'OldVersion': n == 'alpha' ? '8' : '9',
      'Version': 'candidate-only',
      'ManagerVersion': 'runtime-$n',
    },
    {'Package': 'same', 'CurrentState': 'Installed', 'OldVersion': '1'},
    if (n == 'alpha')
      {'Package': 'one-side', 'CurrentState': 'Installed', 'OldVersion': '2'},
    for (var i = 0; i < extraPackages; i++)
      {'Package': 'pkg-$i', 'CurrentState': 'Installed', 'OldVersion': '42'},
    if (partial)
      {
        'Package': 'unknown',
        'CurrentState': 'Installed',
        'Version': 'candidate-only',
      },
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

Widget node(AppController c) => NodePage(
  controller: c,
  node: c.inventory!.nodes.firstWhere((n) => n.name == 'alpha'),
  profileId: c.active!.id,
  generation: c.connectionGeneration,
);
Future<void> mount(
  WidgetTester t,
  AppController c, {
  GlobalKey<NavigatorState>? nav,
  ValueNotifier<AppController?>? launcher,
  bool large = false,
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
          ? node(c)
          : ValueListenableBuilder<AppController?>(
              valueListenable: launcher,
              builder: (_, x, _) => x == null ? const Scaffold() : node(x),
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
  final launch = find.byKey(const Key('open-node-versions'));
  await t.scrollUntilVisible(
    launch.hitTestable(),
    120,
    scrollable: find.descendant(
      of: find.byKey(const Key('node-inspect-list')),
      matching: find.byType(Scrollable),
    ),
  );
  await t.tap(launch);
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t) async {
  final f = find.byKey(const Key('compare-node-versions'));
  expect(f, findsOneWidget);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'node inspector compares only a manually read peer at 320dp/200%',
    (t) async {
      final g = _Gateway(), c = await _make(g);

      try {
        await mount(t, c, large: true);
        expect(g.calls, ['alpha']);
        await open(t);
        expect(g.calls, ['alpha']);
        expect(find.byKey(const Key('read-node-versions-other')), findsNothing);
        g.now = g.now.add(const Duration(seconds: 30));
        final pick = find.byKey(const Key('read-node-versions-beta'));
        await t.ensureVisible(pick);
        await t.pumpAndSettle();
        await t.tap(pick);
        await t.pumpAndSettle();
        expect(g.calls, ['alpha', 'beta']);
        expect(find.textContaining('2026-12-19 08:00:00 UTC'), findsOneWidget);
        expect(find.textContaining('2026-12-19 08:00:30 UTC'), findsOneWidget);
        expect(find.textContaining('1 differing'), findsOneWidget);
        expect(find.textContaining('candidate-only'), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  Future<VoidCallback> button(WidgetTester t) async {
    final peer = find.byKey(const Key('read-node-versions-beta'));
    await t.ensureVisible(peer);
    await t.pumpAndSettle();
    return t.widget<OutlinedButton>(peer).onPressed!;
  }

  for (final event in [
    'cover',
    'owner',
    'foreground',
    'refresh',
    'frozen',
    'lock',
  ]) {
    testWidgets('pending peer reply and held actions retire on $event', (
      t,
    ) async {
      final g = _Gateway();
      if (event == 'frozen') {
        g.fetchedAt = g.now.subtract(const Duration(seconds: 90));
      }
      final c = await _make(g), other = await _make(_Gateway());
      final launcher = ValueNotifier<AppController?>(c),
          nav = GlobalKey<NavigatorState>();
      final lock = AppLockController(_Lock());
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      try {
        await mount(t, c, nav: nav, launcher: launcher, lock: lock);
        await open(t);
        final call = await button(t);
        final gate = g.gate = Completer();
        call();
        call();
        expect(g.calls, ['alpha', 'beta']);
        switch (event) {
          case 'lock':
            lock.profileChanged();
            await lock.authenticate(AppLockAction.open);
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
          case 'foreground':
            c.setForeground(false);
          case 'refresh':
            await c.refresh();
          case 'frozen':
            await t.pump(const Duration(seconds: 31));
        }
        gate.complete(g.report('beta'));
        await t.pumpAndSettle();
        expect(find.textContaining('1 differing'), findsNothing);
        expect(find.byKey(const Key('read-node-versions-beta')), findsNothing);
        call();
        expect(g.calls, ['alpha', 'beta']);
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
  testWidgets('peer and package paging never read and invalidate old buttons', (
    t,
  ) async {
    final g = _Gateway()
      ..extra = ['d', 'e', 'f', 'g', 'h']
      ..extraPackages = 9;
    final c = await _make(g);
    try {
      await mount(t, c);
      await open(t);
      final old = await button(t);
      t
          .widget<TextButton>(find.widgetWithText(TextButton, 'More nodes'))
          .onPressed!();
      await t.pumpAndSettle();
      expect(g.calls, ['alpha']);
      old();
      expect(g.calls, ['alpha']);
      final h = find.byKey(const Key('read-node-versions-h'));
      await t.ensureVisible(h);
      await t.tap(h);
      await t.pumpAndSettle();
      expect(g.calls, ['alpha', 'h']);
      expect(find.textContaining('runtime-alpha'), findsOneWidget);
      expect(find.textContaining('runtime-h'), findsOneWidget);
      final more = find.widgetWithText(TextButton, 'More packages');
      final oldRows = t.widget<TextButton>(more).onPressed!;
      oldRows();
      await t.pumpAndSettle();
      expect(find.text('one-side'), findsOneWidget);
      final prev = t
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Previous packages'),
          )
          .onPressed!;
      prev();
      await t.pumpAndSettle();
      oldRows();
      await t.pumpAndSettle();
      expect(find.text('one-side'), findsNothing);
      expect(g.calls, ['alpha', 'h']);
      expect(t.takeException(), isNull);
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    }
  });
  testWidgets(
    'observed backward clock cannot revive a held peer-read callback',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c);
        await open(t);
        final call = await button(t);
        final original = g.now;
        g.now = original.subtract(const Duration(seconds: 3));
        call();
        expect(g.calls, ['alpha']);
        g.now = original;
        call();
        await t.pumpAndSettle();
        expect(g.calls, ['alpha']);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets(
    'source reload loses its scope while pending and a disposed callback cannot read',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c);
        final reload = t
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) =>
                    w is IconButton && w.tooltip == 'Reload package versions',
              ),
            )
            .onPressed!;
        final gate = g.gate = Completer();
        reload();
        final original = g.now;
        g.now = original.subtract(const Duration(seconds: 2));
        gate.complete(g.report('alpha'));
        await t.pump();
        await t.pump();
        g.now = original;
        t.element(find.byType(NodeVersionsPage)).markNeedsBuild();
        await t.pump();
        expect(
          find.textContaining('This node is no longer current.'),
          findsOneWidget,
        );
        final latest = t
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) =>
                    w is IconButton && w.tooltip == 'Reload package versions',
              ),
            )
            .onPressed;
        expect(latest, isNull);
        await t.pageBack();
        await t.pumpAndSettle();
        reload();
        await t.pumpAndSettle();
        expect(g.calls, ['alpha', 'alpha']);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets(
    'partial or denied peer replaces earlier comparison with a bounded outcome',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c);
        await open(t);
        (await button(t))();
        await t.pumpAndSettle();
        expect(find.textContaining('1 differing'), findsOneWidget);
        g.partial = true;
        (await button(t))();
        await t.pumpAndSettle();
        expect(find.textContaining('Comparison withheld'), findsOneWidget);
        expect(find.textContaining('1 differing'), findsNothing);
        g.denied = true;
        (await button(t))();
        await t.pumpAndSettle();
        expect(find.textContaining('Access denied'), findsOneWidget);
        expect(find.textContaining('private detail'), findsNothing);
        expect(find.textContaining('candidate-only'), findsNothing);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
}
