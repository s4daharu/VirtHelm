import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/storage_page.dart';

const profile = ConnectionProfile(
  id: 'test',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const creds = ApiCredentials(tokenId: 'foo@pve!audit', secret: 'synthetic');
const origin = StoragePool(
  node: 'alpha',
  id: 'bulk',
  type: 'dir',
  active: true,
);
final now = DateTime.utc(2026, 12, 17, 10);

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => creds;
  @override
  Future<void> store(String id, ApiCredentials data) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _Gateway implements PveGateway {
  final calls = <String>[];
  Completer<void>? freeze;
  Completer<void>? storageStarted;
  bool failAll = false;
  @override
  Future<String> version() async {
    calls.add('version');
    return '9.2';
  }

  @override
  Future<Inventory> inventory() async {
    calls.add('inventory');
    return Inventory.fromResources([
      for (final n in ['alpha', 'beta', 'gamma'])
        {'type': 'node', 'node': n, 'status': 'online'},
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls.add('storage');
    final gate = freeze;
    final started = storageStarted;
    if (started != null && !started.isCompleted) started.complete();
    await gate?.future;
    if (failAll) throw Exception('storage unavailable');
    return ReadCollection(
      values: [
        origin,
        const StoragePool(
          node: 'beta',
          id: 'bulk',
          type: 'nfs',
          active: false,
          enabled: true,
          shared: true,
          available: 4000,
        ),
      ],
      permissionDeniedNodes: 1,
    );
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls.add('tasks');
    return ReadCollection(values: []);
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add('unexpected ${invocation.memberName}');
    throw StateError('Unexpected action ${invocation.memberName}');
  }
}

final button = find.byKey(const Key('compare-storage-node-reports'));
Future<void> _open(WidgetTester t) async {
  await t.scrollUntilVisible(
    button,
    180,
    scrollable: find.descendant(
      of: find.byKey(const Key('storage-overview-list')),
      matching: find.byType(Scrollable),
    ),
  );
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button.hitTestable());
  await t.pumpAndSettle();
  expect(find.text('Node reports'), findsOneWidget);
}

Future<void> _run(
  WidgetTester t,
  Future<void> Function(AppController, _Gateway, NavigatorState) run, {
  bool large = false,
}) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(profile, creds);
  final gateway = _Gateway();
  final c = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    inventoryClock: () => now,
  );
  final nav = GlobalKey<NavigatorState>();
  try {
    await c.initialize();
    if (large) {
      t.view.physicalSize = const Size(320, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
    }
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
          child: child!,
        ),
        home: StoragePage(
          controller: c,
          profileId: profile.id,
          generation: c.connectionGeneration,
          storage: origin,
        ),
      ),
    );
    await t.pumpAndSettle();
    gateway.calls.clear();
    await run(c, gateway, nav.currentState!);
  } finally {
    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'Storage overview compares partial node reports at large text without new requests',
    (t) async {
      await _run(t, (c, g, nav) async {
        await _open(t);
        expect(find.textContaining('partial'), findsWidgets);
        expect(find.textContaining('1 node(s) denied access'), findsOneWidget);
        final beta = find.byKey(const Key('node-report-beta'));
        await t.scrollUntilVisible(
          beta,
          220,
          scrollable: find.byType(Scrollable).last,
        );
        expect(
          find.descendant(of: beta, matching: find.text('Backend type: nfs')),
          findsOneWidget,
        );
        final gamma = find.byKey(const Key('node-report-gamma'));
        await t.scrollUntilVisible(
          gamma,
          220,
          scrollable: find.byType(Scrollable).last,
        );
        expect(
          find.descendant(of: gamma, matching: find.textContaining('unknown')),
          findsOneWidget,
        );
        expect(g.calls, isEmpty);
        expect(t.takeException(), isNull);
        nav.pop();
        await t.pumpAndSettle();
        expect(button, findsOneWidget);
      }, large: true);
    },
  );
  for (final event in [
    'refresh',
    'background',
    'cover',
    'expiry',
    'reconnect',
    'offline',
  ]) {
    testWidgets('Storage node reports retire across $event', (t) async {
      await _run(t, (c, g, nav) async {
        await _open(t);
        switch (event) {
          case 'refresh':
            await c.refresh();
          case 'reconnect':
            await c.activate(profile);
          case 'offline':
            c.setDeviceNetworkState(DeviceNetworkState.unavailable);
          case 'background':
            c.setForeground(false);
          case 'cover':
            nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
            nav.pop();
          case 'expiry':
            await t.pump(const Duration(minutes: 2, seconds: 1));
        }
        await t.pumpAndSettle();
        expect(find.text('Comparison expired'), findsOneWidget);
        expect(find.byKey(const Key('node-report-beta')), findsNothing);
      });
    });
  }
  testWidgets(
    'stale callbacks and retained storage reads do not rebind or imply availability',
    (t) async {
      await _run(t, (c, g, nav) async {
        expect(button, findsOneWidget);
        final open = t.widget<OutlinedButton>(button).onPressed!;
        await c.refresh();
        g.calls.clear();
        open();
        await t.pumpAndSettle();
        expect(find.text('Node reports'), findsNothing);
        expect(g.calls, isEmpty);
        g.failAll = true;
        await c.refresh();
        await t.pumpAndSettle();
        expect(button, findsNothing);
      });
    },
  );
  testWidgets(
    'read spanning background and resume is not a new foreground observation',
    (t) async {
      await _run(t, (c, g, nav) async {
        final gate = Completer<void>();
        g.freeze = gate;
        final started = Completer<void>();
        g.storageStarted = started;
        final pending = c.refresh();
        await started.future;
        c.setForeground(false);
        c.setForeground(true);
        final nextGate = Completer<void>();
        g.freeze = nextGate;
        gate.complete();
        await pending;
        await t.pump();
        expect(button, findsNothing);
        nextGate.complete();
        await t.pumpAndSettle();
        expect(button, findsOneWidget);
      });
    },
  );
}
