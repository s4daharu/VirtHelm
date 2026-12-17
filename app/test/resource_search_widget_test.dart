import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/inventory_search.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/guest_page.dart';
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

void main() {
  late _Gateway gateway;
  late AppController controller;
  late int initialCalls;
  final search = find.byTooltip('Search resources');
  final field = find.byKey(const Key('resource-search-field'));
  final web = find.text('LXC 202 · Web · west');
  final vm = find.text('QEMU 101 · Web-202 · east');
  final east = find.text('Storage · vault · east');
  final west = find.text('Storage · vault · west');

  Future<void> open(WidgetTester tester, {bool narrow = false}) async {
    SharedPreferences.setMockInitialValues({});
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    for (final profile in [_profile, _other]) {
      await repo.save(profile, _credentials);
    }
    gateway = _Gateway();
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
        theme: virthelmTheme(Brightness.dark, highContrast: true),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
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
