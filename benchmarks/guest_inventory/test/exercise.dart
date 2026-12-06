import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';

const guestFixtureCount = 200;

const _profile = ConnectionProfile(
  id: 'benchmark',
  name: 'Synthetic benchmark',
  endpoint: 'https://benchmark.invalid:8006',
);
const _fixtureCredential = ApiCredentials(
  tokenId: 'fixture@pve!benchmark',
  secret: 'synthetic-only-not-a-token',
);
const _nodes = [
  Node(name: 'fixture-a', status: 'online'),
  Node(name: 'fixture-b', status: 'online'),
  Node(name: 'fixture-c', status: 'online'),
];

class _FixtureVault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials value) async {
    if (id != _profile.id || value != _fixtureCredential) {
      throw StateError('Only the synthetic benchmark profile is supported.');
    }
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      id == _profile.id ? _fixtureCredential : null;

  @override
  Future<void> remove(String id) async {}
}

class _FixtureGateway implements PveGateway {
  final _guests = List<Guest>.unmodifiable(
    List.generate(guestFixtureCount, (index) {
      final number = (index + 1).toString().padLeft(3, '0');
      return Guest(
        node: _nodes[index % _nodes.length].name,
        vmid: 100 + index,
        kind: index.isEven ? 'qemu' : 'lxc',
        name: 'Fixture workload $number',
        status: index % 3 == 0 ? 'stopped' : 'running',
      );
    }),
  );

  @override
  Future<String> version() async => '9.2.0';

  @override
  Future<Inventory> inventory() async =>
      Inventory(nodes: _nodes, guests: _guests, fetchedAt: DateTime.now());

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection(values: const []);

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: const []);

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Only synthetic inventory reads are supported.');
}

Future<AppController> _loadFixture() async {
  SharedPreferences.setMockInitialValues({});
  final repository = ProfileRepository(
    await SharedPreferences.getInstance(),
    _FixtureVault(),
  );
  await repository.save(_profile, _fixtureCredential);
  final gateway = _FixtureGateway();
  final controller = AppController(
    repository: repository,
    gatewayFactory: (profile, credentials) {
      if (profile.id != _profile.id || credentials != _fixtureCredential) {
        throw StateError('Unexpected benchmark profile.');
      }
      return gateway;
    },
  );
  await controller.activate(_profile);
  return controller;
}

typedef TraceAction = Future<void> Function(Future<void> Function());

Future<void> exerciseGuestInventory(
  WidgetTester tester, {
  TraceAction? trace,
}) async {
  final controller = await tester.runAsync(_loadFixture);
  if (controller == null) throw StateError('Benchmark fixture did not load.');
  try {
    expect(controller.inventory?.guests.length, guestFixtureCount);
    await tester.pumpWidget(
      MaterialApp(
        theme: virthelmTheme(Brightness.light),
        home: Scaffold(
          appBar: AppBar(title: const Text('VirtHelm synthetic benchmark')),
          body: GuestInventoryTab(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fixture workload 001'), findsOneWidget);

    final list = find.byType(CustomScrollView);
    final search = find.byKey(const Key('guest-search'));
    Future<void> scrollAndSearch() async {
      for (var i = 0; i < 5; i++) {
        await tester.fling(list, const Offset(0, -420), 1200);
        await tester.pumpAndSettle();
      }
      expect(find.text('Fixture workload 001').hitTestable(), findsNothing);
      for (var i = 0; i < 6; i++) {
        await tester.fling(list, const Offset(0, 440), 1200);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(search);
      await tester.enterText(search, 'workload 173');
      await tester.pumpAndSettle();
      expect(find.text('Fixture workload 173'), findsOneWidget);
      expect(find.text('Fixture workload 001'), findsNothing);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      expect(find.text('Fixture workload 001'), findsOneWidget);
    }

    if (trace == null) {
      await scrollAndSearch();
    } else {
      await trace(scrollAndSearch);
    }
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  }
}
