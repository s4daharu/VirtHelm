import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/node_page.dart';

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _Controller extends AppController {
  _Controller(ProfileRepository repository) : super(repository: repository);

  final now = DateTime.now();
  final reads = <String>[];
  Completer<NodeMetricSeries?>? pending;

  bool readAvailable = true;
  int readEpoch = 0;

  void changeReadAccess(bool available) {
    readAvailable = available;
    readEpoch++;
    notifyListeners();
  }

  final Object _testConfiguration = Object();

  @override
  ForegroundReadSession? nodeHistorySession({
    required String profileId,
    required int generation,
    required String node,
  }) {
    if (active?.id != profileId ||
        generation != connectionGeneration ||
        inventory?.nodes.where((row) => row.name == node).length != 1 ||
        !readAvailable) {
      return null;
    }
    return (
      foregroundEpoch: 0,
      connection: (
        profileId: profileId,
        generation: generation,
        networkEpoch: readEpoch,
        authEpoch: 0,
        configuration: _testConfiguration,
      ),
    );
  }

  NodeMetricSeries history(String name) => NodeMetricSeries(
    points: List.generate(
      7,
      (i) => NodeMetricPoint(
        timestamp: now.subtract(Duration(minutes: (6 - i) * 10)),
        cpuFraction: name == 'pve1' ? 0.2 : 0.8,
        memoryFraction: name == 'pve1' ? 0.4 : 0.6,
      ),
    ),
  );

  @override
  Future<NodeMetricSeries?> inspectNodeMetrics({
    required String profileId,
    required int generation,
    required Node node,
    required NodeMetricTimeframe timeframe,
  }) async {
    reads.add(node.name);
    if (node.name == 'pve2' && pending != null) return pending!.future;
    return history(node.name);
  }
}

void main() {
  const primary = Node(name: 'pve1', status: 'online');
  const peer = Node(name: 'pve2', status: 'online');

  Future<_Controller> open(
    WidgetTester tester, {
    bool duplicate = false,
    bool compact = false,
  }) async {
    tester.view.physicalSize = compact
        ? const Size(320, 700)
        : const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _Controller(ProfileRepository(prefs, _Vault()));
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.inventory = Inventory(
      nodes: [
        primary,
        peer,
        if (duplicate) const Node(name: ' pve2 ', status: 'online'),
      ],
      guests: const [],
      fetchedAt: DateTime.now(),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: compact
            ? (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              )
            : null,
        home: NodePage(
          controller: controller,
          node: primary,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    if (compact) {
      await tester.tap(find.byKey(const Key('node-section-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('node-section-1')));
    } else {
      await tester.tap(find.byKey(const Key('node-metrics-tab')));
    }
    await tester.pumpAndSettle();
    expect(controller.reads, isEmpty);
    final load = find.text('Load history');
    if (compact) {
      await tester.scrollUntilVisible(
        load,
        130,
        scrollable: find.descendant(
          of: find.byKey(const Key('node-metrics-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(load);
    await tester.pumpAndSettle();
    expect(controller.reads, ['pve1']);
    return controller;
  }

  Future<void> selectPeer(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('node-comparison-peer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('node-comparison-choice-pve2')));
    await tester.pumpAndSettle();
  }

  testWidgets('peer read is explicit and timeframe change clears results', (
    tester,
  ) async {
    final controller = await open(tester);
    await selectPeer(tester);
    expect(controller.reads, ['pve1']);
    await tester.tap(find.byKey(const Key('load-node-comparison')));
    await tester.pumpAndSettle();
    expect(controller.reads, ['pve1', 'pve2']);
    expect(find.text('7 matched RRD samples'), findsOneWidget);
    expect(find.text('Peer: pve2'), findsOneWidget);
    expect(find.text('CPU 80.0% • memory 60.0%'), findsOneWidget);
    await tester.tap(find.text('24 hours'));
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(controller.reads, ['pve1', 'pve2']);
  });

  testWidgets('ambiguous peer cannot be selected or fetched', (tester) async {
    final controller = await open(tester, duplicate: true);
    expect(find.byKey(const Key('node-comparison-peer')), findsNothing);
    expect(controller.reads, ['pve1']);
  });

  testWidgets('new inventory discards delayed and previously shown results', (
    tester,
  ) async {
    final controller = await open(tester);
    await selectPeer(tester);
    const compare = Key('load-node-comparison');

    void refreshInventory() {
      controller.inventory = Inventory(
        nodes: const [primary, peer],
        guests: const [],
        fetchedAt: DateTime.now(),
      );
      controller.notifyListeners();
    }

    final delayed = Completer<NodeMetricSeries?>();
    controller.pending = delayed;
    await tester.tap(find.byKey(compare));
    await tester.pump();
    expect(controller.reads, ['pve1', 'pve2']);
    refreshInventory();
    delayed.complete(controller.history('pve2'));
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsNothing);

    controller.pending = null;
    await tester.tap(find.byKey(compare));
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsOneWidget);
    refreshInventory();
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(controller.reads, ['pve1', 'pve2', 'pve2']);
  });

  testWidgets('profile switch redacts a delayed peer response', (tester) async {
    final controller = await open(tester);
    await selectPeer(tester);
    controller.pending = Completer<NodeMetricSeries?>();
    await tester.tap(find.byKey(const Key('load-node-comparison')));
    await tester.pump();
    expect(controller.reads, ['pve1', 'pve2']);
    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    controller.pending!.complete(controller.history('pve2'));
    await tester.pumpAndSettle();
    expect(find.text('Node unavailable'), findsOneWidget);
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(find.text('Peer: pve2'), findsNothing);
  });

  testWidgets('node chart and peer response expire on read loss', (
    tester,
  ) async {
    final controller = await open(tester);
    await selectPeer(tester);
    final pending = Completer<NodeMetricSeries?>();
    controller.pending = pending;
    await tester.tap(find.byKey(const Key('load-node-comparison')));
    await tester.pump();
    expect(controller.reads, ['pve1', 'pve2']);
    controller.changeReadAccess(false);
    await tester.pumpAndSettle();
    expect(
      find.text('Reconnect or refresh the overview to load history.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('sparkline-table-CPU average')),
      findsNothing,
    );
    expect(find.byKey(const Key('node-comparison-peer')), findsNothing);
    controller.changeReadAccess(true);
    await tester.pumpAndSettle();
    expect(controller.reads, ['pve1', 'pve2']);
    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    pending.complete(controller.history('pve2'));
    await tester.pumpAndSettle();
    expect(controller.reads, ['pve1', 'pve2', 'pve1']);
    expect(
      find.byKey(const ValueKey('sparkline-table-CPU average')),
      findsOneWidget,
    );
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(find.text('Peer: pve2'), findsNothing);
  });

  testWidgets(
    'node peer search fits large text and expires on inventory change',
    (tester) async {
      addTearDown(tester.view.resetViewInsets);
      final controller = await open(tester, compact: true);
      final metrics = find.descendant(
        of: find.byKey(const Key('node-metrics-list')),
        matching: find.byType(Scrollable),
      );
      final picker = find.byKey(const Key('node-comparison-peer'));
      await tester.scrollUntilVisible(picker, 140, scrollable: metrics);
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('node-comparison-search'));
      await tester.enterText(search, 'missing');
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      expect(find.text('No matching peer nodes'), findsOneWidget);
      await tester.enterText(search, ' PVE2 ');
      await tester.pumpAndSettle();
      final choice = find.byKey(const ValueKey('node-comparison-choice-pve2'));
      expect(choice.hitTestable(), findsOneWidget);
      expect(controller.reads, ['pve1']);
      controller.inventory = Inventory(
        nodes: const [primary, peer],
        guests: const [],
        fetchedAt: DateTime.now(),
      );
      controller.notifyListeners();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Peer selection expired'), findsOneWidget);
      expect(choice, findsNothing);
      expect(controller.reads, ['pve1']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('open node sample table redacts when read access ends', (
    tester,
  ) async {
    final controller = await open(tester);
    final table = find.byKey(const ValueKey('sparkline-table-CPU average'));
    await tester.ensureVisible(table);
    await tester.pumpAndSettle();
    await tester.tap(table);
    await tester.pumpAndSettle();
    final samples = find.byKey(const ValueKey('sparkline-data-CPU average'));
    expect(samples, findsOneWidget);
    controller.changeReadAccess(false);
    await tester.pumpAndSettle();
    expect(samples, findsNothing);
    expect(find.text('History no longer available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
