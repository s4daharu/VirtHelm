import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/inventory_search.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/foreground_route_observer.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/connections_page.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/storage_page.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'lab',
  name: 'Test lab',
  endpoint: 'https://lab.example',
);
const _other = ConnectionProfile(
  id: 'other',
  name: 'Other lab',
  endpoint: 'https://other.example',
);
const _credentials = ApiCredentials(
  tokenId: 'reader@pve!test',
  secret: 'fixture',
);

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;
  @override
  Future<void> remove(String id) async {}
}

class _Gateway extends Fake implements PveGateway {
  int calls = 0;
  DateTime now = DateTime.now();
  String name = 'Web';
  Completer<void>? pending;
  bool partial = false;
  bool missingStorage = false;
  bool ambiguous = false;

  @override
  Future<String> version() async {
    calls++;
    return '8.4';
  }

  @override
  Future<Inventory> inventory() async {
    calls++;
    await pending?.future;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'east', 'status': 'online'},
      {'type': 'node', 'node': 'west', 'status': 'online'},
      if (ambiguous) {'type': 'node', 'node': 'west'},
      if (ambiguous) {'type': 'node'},
      {'type': 'qemu', 'vmid': 101, 'name': 'Web-202', 'node': 'east'},
      {'type': 'lxc', 'vmid': 202, 'name': name, 'node': 'west'},
      if (partial) {'type': 'qemu'},
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls++;
    const west = StoragePool(id: 'vault', node: 'west', type: 'dir');
    return ReadCollection(
      values: [
        const StoragePool(id: 'vault', node: 'east', type: 'dir'),
        west,
        if (ambiguous) west,
      ],
      failedNodes: missingStorage ? 1 : 0,
    );
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls++;
    return ReadCollection(values: []);
  }

  @override
  void close() {}
}

class _LockPlatform extends Fake implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => false;
}

void main() {
  late _Gateway gateway;
  late AppController controller;
  late int initialCalls;
  final search = find.byTooltip('Search resources and workspaces');
  final field = find.byKey(const Key('resource-search-field'));
  final web = find.text('LXC 202 · Web · west');
  final vm = find.text('QEMU 101 · Web-202 · east');
  final east = find.text('Storage · vault · east');
  final west = find.text('Storage · vault · west');

  Future<void> open(
    WidgetTester tester, {
    bool narrow = false,
    bool stars = false,
    String guestName = 'Web',
    ValueNotifier<bool>? showShell,
    ValueNotifier<AppLockController?>? access,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    for (final profile in [_profile, _other]) {
      await repo.save(profile, _credentials);
    }
    if (stars) {
      await repo.setNodeFavorite(_profile, 'west', true);
      await repo.setGuestFavorite(_profile.id, 'lxc:west:202', true);
      await repo.setGuestFavorite(_profile.id, 'qemu:west:101', true);
      await repo.setGuestFavorite(_other.id, 'qemu:east:101', true);
    }
    gateway = _Gateway()..name = guestName;
    controller = AppController(
      repository: repo,
      gatewayFactory: (_, _) => gateway,
      inventoryClock: () => gateway.now,
    );
    addTearDown(controller.dispose);
    await controller.activate(_profile);
    initialCalls = gateway.calls;
    if (narrow) {
      tester.view.physicalSize = const Size(320, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [ForegroundRouteObserver()],
        theme: virthelmTheme(Brightness.dark, highContrast: true),
        builder: (context, child) {
          final content = MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
            child: child!,
          );
          return access == null
              ? content
              : ValueListenableBuilder(
                  valueListenable: access,
                  builder: (_, lock, _) =>
                      AppLockScope(lock: lock!, child: content),
                );
        },
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => showShell == null
              ? ShellPage(controller: controller)
              : ValueListenableBuilder(
                  valueListenable: showShell,
                  builder: (_, show, _) => show
                      ? ShellPage(controller: controller)
                      : const SizedBox(),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (stars) return;
    expect(search.hitTestable(), findsOneWidget);
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(field.hitTestable(), findsOneWidget);
  }

  Future<void> query(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  VoidCallback capture(WidgetTester tester, Finder target) => tester
      .widget<OutlinedButton>(
        find.ancestor(of: target, matching: find.byType(OutlinedButton)),
      )
      .onPressed!;

  final starsEntry = find.byKey(const Key('home-stars'));
  Future<void> revealStars(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      starsEntry,
      140,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('home-overview-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(starsEntry);
  }

  Future<void> enterStars(WidgetTester tester) async {
    await revealStars(tester);
    await tester.tap(starsEntry);
    await tester.pumpAndSettle();
  }

  for (final chooseNode in [true, false]) {
    testWidgets(
      'Home stars opens exact current target, narrow screen, node=$chooseNode',
      (t) async {
        await open(t, narrow: true, stars: true);
        await enterStars(t);
        expect(find.text('Starred resources'), findsOneWidget);
        expect(
          find.text('1 saved star is not available in this observation.'),
          findsOneWidget,
        );
        expect(vm, findsNothing);
        final target = chooseNode ? find.text('Node · west') : web;
        await t.scrollUntilVisible(
          target,
          100,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('stars-list')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
        expect(find.byType(chooseNode ? NodePage : GuestPage), findsOneWidget);
        expect(gateway.calls, initialCalls);
        expect(t.takeException(), isNull);
        controller.setForeground(false);
      },
    );
  }

  testWidgets('same-frame cover permanently retires held star selection', (
    t,
  ) async {
    await open(t, stars: true);
    await enterStars(t);
    final held = capture(t, web);
    final nav = Navigator.of(t.element(web));
    unawaited(
      nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
    );
    nav.pop();
    held();
    await t.pumpAndSettle();
    expect(find.text('Starred resources expired'), findsOneWidget);
    expect(web, findsNothing);
    expect(find.byType(GuestPage), findsNothing);
    expect(gateway.calls, initialCalls);
    controller.setForeground(false);
  });

  testWidgets(
    'Home cover invalidates held opener but leaves a fresh button usable',
    (t) async {
      await open(t, stars: true);
      await revealStars(t);
      final held = t.widget<OutlinedButton>(starsEntry).onPressed!;
      final nav = Navigator.of(t.element(starsEntry));
      unawaited(
        nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
      );
      nav.pop();
      held();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('stars-list')), findsNothing);
      await t.tap(starsEntry);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('stars-list')), findsOneWidget);
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'a same-frame cover of Home after choosing a star cancels the pending detail handoff',
    (t) async {
      await open(t, stars: true);
      await enterStars(t);
      final nav = Navigator.of(t.element(web));
      capture(t, web)();
      unawaited(
        nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
      );
      nav.pop();
      await t.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  for (final reason in [
    'expiry',
    'refresh',
    'favorites',
    'profile',
    'lock',
    'home',
  ]) {
    testWidgets('held star cannot navigate after $reason changes', (t) async {
      final lock = AppLockController(_LockPlatform());
      final replacement = AppLockController(_LockPlatform());
      await lock.load();
      final access = ValueNotifier<AppLockController?>(lock);
      addTearDown(() {
        access.dispose();
        lock.dispose();
        replacement.dispose();
      });
      await open(t, stars: true, access: access);
      await enterStars(t);
      final held = capture(t, web);
      switch (reason) {
        case 'expiry':
          await t.pump(const Duration(minutes: 2));
        case 'refresh':
          await controller.refresh();
        case 'favorites':
          await controller.setGuestFavorite(
            controller.inventory!.guests.last,
            false,
          );
        case 'profile':
          await controller.activate(_other);
        case 'lock':
          access.value = replacement;
          await t.pump();
        case 'home':
          controller.requestIncidentCenter();
      }
      final before = gateway.calls;
      held();
      await t.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(find.text('Starred resources expired'), findsOneWidget);
      expect(web, findsNothing);
      expect(gateway.calls, before);
      expect(t.takeException(), isNull);
      controller.setForeground(false);
    });
  }

  for (final reason in ['refresh', 'cover']) {
    testWidgets('detail first mount rejects $reason after Stars hands off', (
      t,
    ) async {
      await open(t, stars: true);
      await enterStars(t);
      final nav = Navigator.of(t.element(web));
      capture(t, web)();
      await t.idle(); // complete pop and push; do not draw the destination yet
      if (reason == 'refresh') {
        await controller.refresh();
      } else {
        unawaited(
          nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
        );
        nav.pop();
      }
      final before = gateway.calls;
      await t.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(find.text('Starred selection expired'), findsOneWidget);
      expect(controller.recentResources, isEmpty);
      expect(gateway.calls, before);
      controller.setForeground(false);
    });
  }

  final taskSpace = find.byKey(const Key('workspace-tasks'));
  testWidgets(
    'workspace matches stay separate from a guest with the same name; only a reviewed choice navigates',
    (tester) async {
      await open(tester, narrow: true, guestName: 'Tasks');
      await query(tester, '  tAsKs  ');
      final guest = find.text('LXC 202 · Tasks · west');
      expect(find.text('Workspaces'), findsOneWidget);
      expect(taskSpace, findsOneWidget);
      expect(guest, findsOneWidget);
      expect(
        tester.getTopLeft(taskSpace).dy,
        lessThan(tester.getTopLeft(guest).dy),
      );
      final retired = tester.widget<OutlinedButton>(taskSpace).onPressed!;
      await query(tester, 'delete all');
      retired();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      expect(taskSpace, findsNothing);
      await query(tester, 'tasks');
      await tester.ensureVisible(guest);
      await tester.tap(guest);
      await tester.pumpAndSettle();
      expect(
        tester.widget<GuestPage>(find.byType(GuestPage)).guest.name,
        'Tasks',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(taskSpace);
      expect(tester.getSize(taskSpace).height, greaterThanOrEqualTo(48));
      await tester.tap(taskSpace);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2,
      );
      expect(gateway.calls, initialCalls);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'workspace aliases navigate to existing tabs and local connections without activating a profile',
    (tester) async {
      await open(tester);
      for (final (alias, destination, index) in [
        ('inventory', 'guests', 1),
        ('alerts', 'incidents', 3),
        ('preferences', 'settings', 4),
        ('profiles', 'connections', 4),
      ]) {
        await query(tester, alias);
        await tester.tap(find.byKey(Key('workspace-$destination')));
        await tester.pumpAndSettle();
        if (destination == 'connections') {
          expect(find.byType(ConnectionsPage), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .selectedIndex,
          index,
        );
        expect(controller.active?.id, 'lab');
        expect(gateway.calls, initialCalls);
        await tester.tap(search);
        await tester.pumpAndSettle();
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        4,
      );
      controller.setForeground(false);
    },
  );

  testWidgets(
    'handoff rechecks the session between choosing a tab and returning to shell',
    (tester) async {
      await open(tester);
      await query(tester, 'tasks');
      tester.widget<OutlinedButton>(taskSpace).onPressed!();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  for (final reason in [
    'offline',
    'switch',
    'refresh',
    'background',
    'lock',
    'shell replaced',
    'covered',
  ]) {
    testWidgets('workspace callback is not reusable after $reason', (
      tester,
    ) async {
      final show = ValueNotifier(true);
      final lock = AppLockController(_LockPlatform());
      await lock.load();
      final otherLock = AppLockController(_LockPlatform());
      final access = ValueNotifier<AppLockController?>(lock);
      addTearDown(() {
        show.dispose();
        access.dispose();
        lock.dispose();
        otherLock.dispose();
      });
      await open(tester, showShell: show, access: access);
      await query(tester, 'tasks');
      final stale = tester.widget<OutlinedButton>(taskSpace).onPressed!;
      switch (reason) {
        case 'offline':
          controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        case 'switch':
          await controller.activate(_other);
        case 'refresh':
          await controller.refresh();
        case 'background':
          controller.setForeground(false);
          controller.setForeground(true);
          // Resuming normally refreshes the controller independently of search.
          await tester.pumpAndSettle();
        case 'lock':
          access.value = otherLock;
          await tester.pump();
        case 'shell replaced':
          show.value = false;
          await tester.pump();
          show.value = true;
          await tester.pump();
        case 'covered':
          Navigator.of(tester.element(field)).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  Scaffold(appBar: AppBar(), body: const Text('Cover')),
            ),
          );
          await tester.pumpAndSettle();
      }
      final prior = gateway.calls;
      stale();
      await tester.pumpAndSettle();
      if (reason == 'covered') {
        expect(find.text('Cover'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      if (reason != 'refresh' && reason != 'covered') {
        expect(taskSpace, findsNothing);
      }
      if (reason == 'lock') access.value = lock;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      expect(gateway.calls, prior);
      controller.setForeground(false);
    });
  }

  test(
    'a late duplicate invalidates the earlier VMID even when its name differs',
    () {
      final guests = [
        for (var id = 101; id <= 5100; id++)
          Guest(
            node: 'east',
            vmid: id,
            name: 'guest-$id',
            kind: 'qemu',
            status: 'running',
          ),
        const Guest(
          node: 'west',
          vmid: 101,
          name: 'conflict',
          kind: 'lxc',
          status: 'running',
        ),
      ];
      final inventory = Inventory(
        nodes: const [],
        guests: guests,
        fetchedAt: DateTime.now(),
      );
      final index = InventorySearch(inventory, const []);
      expect(index.matches('guest-5100'), [guests[4999]]);
      expect(index.matches('conflict'), isEmpty);
      expect(index.matches('guest-101'), isNot(contains(guests.first)));
      expect(index.matches('  '), hasLength(4999));
      expect(index.omitted, isTrue);
    },
  );

  testWidgets(
    'global search prioritizes exact names and VMIDs and clears locally',
    (tester) async {
      await open(tester);
      expect(find.text('Test lab'), findsOneWidget);
      expect(
        tester.widget<TextField>(field).enableIMEPersonalizedLearning,
        isFalse,
      );
      for (final value in ['  wEb  ', '202']) {
        await query(tester, value);
        expect(tester.getTopLeft(web).dy, lessThan(tester.getTopLeft(vm).dy));
        expect(east, findsNothing);
      }
      final obsolete = capture(tester, web);
      await query(tester, 'nothing-here');
      obsolete();
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(find.text('No matching resources'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear resource search'));
      await tester.pumpAndSettle();
      expect(web, findsOneWidget);
      expect(vm, findsOneWidget);
      expect(find.text('Node · west'), findsOneWidget);
      expect(east, findsOneWidget);
      expect(west, findsOneWidget);
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'opening from another tab starts a new query and preserves the tab',
    (tester) async {
      await open(tester);
      await query(tester, 'vault');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tasks'));
      await tester.pumpAndSettle();
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(web, findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2,
      );
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  for (final (value, label, type) in [
    ('WESt', 'Node · west', NodePage),
    ('01', 'QEMU 101 · Web-202 · east', GuestPage),
    ('Web', 'LXC 202 · Web · west', GuestPage),
    ('Aul', 'Storage · vault · west', StoragePage),
  ]) {
    testWidgets('search opens exact $label at 320dp and 200% text', (
      tester,
    ) async {
      await open(tester, narrow: true);
      await query(tester, value);
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      expect(
        tester
            .getSize(
              find.ancestor(of: target, matching: find.byType(OutlinedButton)),
            )
            .height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(target);
      await tester.pumpAndSettle();
      final page = tester.widget(find.byType(type));
      final targetObject = switch (page) {
        GuestPage p => p.guest,
        StoragePage p => p.storage,
        NodePage p => p.node,
        _ => throw StateError('Wrong detail route'),
      };
      expect(
        targetObject,
        same(switch (value) {
          'WESt' => controller.inventory!.nodes.last,
          'Aul' => controller.storages.last,
          _ => controller.inventory!.guests[value == '01' ? 0 : 1],
        }),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, value);
      expect(gateway.calls, initialCalls);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    });
  }

  testWidgets(
    'search keeps the query on refresh but rejects retired and incomplete rows',
    (tester) async {
      await open(tester);
      await query(tester, '202');
      final retired = capture(tester, web);
      gateway.name = 'Replacement';
      gateway.pending = Completer<void>();
      final refresh = controller.refresh();
      await tester.pump();
      expect(web, findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, '202');
      gateway.pending!.complete();
      await refresh;
      retired();
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(web, findsNothing);
      expect(find.text('LXC 202 · Replacement · west'), findsOneWidget);
      expect(east, findsNothing);
      await query(tester, 'vault');
      final oldStorage = capture(tester, west);
      gateway.missingStorage = true;
      await controller.refresh();
      oldStorage();
      await tester.pumpAndSettle();
      expect(find.byType(StoragePage), findsNothing);
      expect(west, findsNothing);
      expect(east, findsNothing);
      expect(find.textContaining('Storage excluded'), findsOneWidget);
      await query(tester, '101');
      expect(vm, findsOneWidget);
      gateway.partial = true;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(vm, findsNothing);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'ambiguous or placeholder identities are excluded before filtering',
    (tester) async {
      await open(tester);
      gateway.ambiguous = true;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Node · Unknown'), findsNothing);
      expect(find.text('Node · west'), findsNothing);
      expect(west, findsNothing);
      expect(east, findsOneWidget);
      expect(find.textContaining('ambiguous'), findsOneWidget);
      controller.setForeground(false);
    },
  );

  for (final reason in [
    'background',
    'reconnect',
    'switch',
    'offline',
    'expiry',
  ]) {
    testWidgets('search hides earlier rows and ignores late taps on $reason', (
      tester,
    ) async {
      await open(tester);
      await query(tester, 'Web');
      final tap = capture(tester, web);
      switch (reason) {
        case 'background':
          controller.setForeground(false);
          controller.setForeground(true);
        case 'reconnect':
          await controller.activate(_profile);
        case 'switch':
          await controller.activate(_other);
        case 'offline':
          controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        case 'expiry':
          gateway.now = gateway.now.add(const Duration(minutes: 2));
          await tester.pump(const Duration(minutes: 2));
      }
      tap();
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(web, findsNothing);
      expect(vm, findsNothing);
      expect(field, findsNothing);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    });
  }
}
