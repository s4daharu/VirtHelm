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
import 'package:virthelm/ui/foreground_route_observer.dart';
import 'package:virthelm/main.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';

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
  available: 3 * 1048576,
  total: 8 * 1048576,
  used: 1048576,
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
  bool partial = false;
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
      permissionDeniedNodes: partial ? 1 : 0,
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

final button = find.byKey(const Key('storage-demand-entry'));
Future<void> _showEntry(WidgetTester t) async {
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
}

Future<void> _open(WidgetTester t) async {
  await _showEntry(t);
  await t.tap(button.hitTestable());
  await t.pumpAndSettle();
  expect(find.text('Capacity worksheet'), findsOneWidget);
}

Future<void> _run(
  WidgetTester t,
  Future<void> Function(AppController, _Gateway, NavigatorState) run, {
  bool large = false,
  AppLockController? lock,
  ValueNotifier<int>? owner,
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
        navigatorObservers: [ForegroundRouteObserver()],
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
          child: lock == null
              ? child!
              : AppLockScope(lock: lock, child: child!),
        ),
        home: owner == null
            ? StoragePage(
                controller: c,
                profileId: profile.id,
                generation: c.connectionGeneration,
                storage: origin,
              )
            : ValueListenableBuilder<int>(
                valueListenable: owner,
                builder: (_, revision, _) => StoragePage(
                  key: ValueKey(revision),
                  controller: c,
                  profileId: profile.id,
                  generation: c.connectionGeneration,
                  storage: origin,
                ),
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

final class _Lock implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      AppLockProof.verified;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<void> _show(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'production app installs the observer only on the active unlocked navigator',
    (t) async {
      final repository = ProfileRepository(
        await SharedPreferences.getInstance(),
        _Vault(),
      );
      await t.pumpWidget(
        VirtHelmApp(repository: repository, appLockPlatform: _Lock()),
      );
      await t.pumpAndSettle();
      NavigatorState nav() => t.state(find.byType(Navigator));
      Iterable<ForegroundRouteObserver> observers() =>
          nav().widget.observers.whereType<ForegroundRouteObserver>();
      final lock = t.widget<AppLockScope>(find.byType(AppLockScope)).notifier!;
      expect(observers(), isEmpty);
      await lock.authenticate(AppLockAction.open);
      await t.pumpAndSettle();
      final first = nav();
      final observer = observers().single;
      expect(observer.navigator, same(first));
      lock.profileChanged();
      await t.pumpAndSettle();
      expect(observers(), isEmpty);
      expect(observer.navigator, isNull);
      await lock.authenticate(AppLockAction.open);
      await t.pumpAndSettle();
      expect(nav(), isNot(same(first)));
      expect(observers().single.navigator, same(nav()));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'real Storage route: narrow large text, multi-component demand and reserve, no requests',
    (t) async {
      await _run(t, (c, g, nav) async {
        await _open(t);
        expect(find.textContaining('alpha'), findsWidgets);
        final qty = find.byKey(const Key('disks-count'));
        await _show(t, qty);
        await t.enterText(qty, '2');
        final qty2 = find.byKey(const Key('volumes-count'));
        await _show(t, qty2);
        await t.enterText(qty2, '1');
        final r = find.byKey(const Key('reserve-size'));
        await _show(t, r);
        await t.enterText(r, '1');
        final calculate = find.byKey(const Key('storage-demand-calculate'));
        await _show(t, calculate);
        await t.tap(calculate);
        await t.pumpAndSettle();
        expect(find.text('Shortfall: 1.0 MiB (1048576 B)'), findsOneWidget);
        expect(
          find.text('Total requested including reserve: 4.0 MiB (4194304 B)'),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
        expect(g.calls, isEmpty);
      }, large: true);
    },
  );
  testWidgets(
    'replaced origin owner retires open worksheet even with same exact observation',
    (t) async {
      final owner = ValueNotifier(0);
      await _run(t, (c, g, nav) async {
        await _open(t);
        owner.value = 1;
        await t.pump();
        owner.value = 0;
        await t.pumpAndSettle();
        expect(find.text('Worksheet expired'), findsOneWidget);
        expect(g.calls, isEmpty);
      }, owner: owner);
      owner.dispose();
    },
  );
  for (final event in ['tab', 'other cover', 'opened then popped']) {
    testWidgets('old open callback retires across $event ABA', (t) async {
      await _run(t, (c, g, n) async {
        final open = t.widget<OutlinedButton>(button).onPressed!;
        switch (event) {
          case 'tab':
            final tabs = DefaultTabController.of(t.element(button));
            tabs.animateTo(1);
            tabs.animateTo(0);
          case 'other cover':
            n.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
            n.pop();
          case 'opened then popped':
            await _open(t);
            n.pop();
        }
        await t.pumpAndSettle();
        open();
        await t.pumpAndSettle();
        expect(find.text('Capacity worksheet'), findsNothing);
        if (event == 'tab') {
          // Let the actual TabBarView settle on Overview after the synchronous
          // A/B/A callback test; the framework can still be completing a swipe.
          await t.tap(find.byKey(const Key('storage-overview-tab')));
          await t.pumpAndSettle();
        }
        await _open(t);
        expect(g.calls, isEmpty);
      });
    });
  }
  for (final cover in ['section popup', 'same-frame dialog']) {
    testWidgets(
      'entry rejects retained callback after $cover; fresh callback works',
      (t) async {
        await _run(t, (c, g, n) async {
          await _showEntry(t);
          final old = t.widget<OutlinedButton>(button).onPressed!;
          VoidCallback? underCover;
          if (cover == 'section popup') {
            await t.tap(find.byKey(const Key('storage-section-menu')));
            await t.pumpAndSettle();
            expect(find.byKey(const Key('storage-section-0')), findsOneWidget);
            underCover = t.widget<OutlinedButton>(button).onPressed;
            n.pop();
            await t.pumpAndSettle();
            underCover?.call();
            await t.pumpAndSettle();
            expect(find.text('Capacity worksheet'), findsNothing);
          } else {
            n.push(
              DialogRoute<void>(
                context: t.element(button),
                builder: (_) =>
                    const AlertDialog(content: Text('Fixture only')),
              ),
            );
            n.pop();
          }
          old();
          await t.pumpAndSettle();
          expect(find.text('Capacity worksheet'), findsNothing);
          await _open(t);
          expect(g.calls, isEmpty);
        }, large: cover == 'section popup');
      },
    );
  }
  for (final event in [
    'refresh',
    'offline',
    'cover',
    'background',
    'lock',
    'expiry',
    'reconnect',
  ]) {
    testWidgets('worksheet cannot rebind across $event', (t) async {
      final lock = AppLockController(_Lock());
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      await _run(t, (c, g, nav) async {
        await _open(t);
        final calc = t
            .widget<FilledButton>(
              find.byKey(const Key('storage-demand-calculate')),
            )
            .onPressed!;
        switch (event) {
          case 'refresh':
            await c.refresh();
          case 'offline':
            c.setDeviceNetworkState(DeviceNetworkState.unavailable);
          case 'cover':
            nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
            nav.pop();
          case 'background':
            c.setForeground(false);
            c.setForeground(true);
          case 'lock':
            lock.profileChanged();
            await lock.authenticate(AppLockAction.open);
          case 'expiry':
            await t.pump(const Duration(minutes: 2, seconds: 1));
          case 'reconnect':
            await c.activate(profile);
        }
        calc();
        await t.pumpAndSettle();
        expect(find.text('Worksheet expired'), findsOneWidget);
        expect(find.byKey(const Key('storage-demand-calculate')), findsNothing);
      }, lock: lock);
      lock.dispose();
    });
  }
  testWidgets(
    'refresh rejects retained open callback; partial snapshot has no entry',
    (t) async {
      await _run(t, (c, g, nav) async {
        final old = t.widget<OutlinedButton>(button).onPressed!;
        await c.refresh();
        old();
        await t.pumpAndSettle();
        expect(find.text('Capacity worksheet'), findsNothing);
        g.partial = true;
        await c.refresh();
        await t.pumpAndSettle();
        expect(button, findsNothing);
      });
    },
  );
}
