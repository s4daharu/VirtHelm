import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/guest_page.dart';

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
  final reads = <int>[];
  final readNodes = <String>[];
  Completer<GuestMetricSeries?>? pending;

  bool readAvailable = true;
  int readEpoch = 0;

  void changeReadAccess(bool available) {
    readAvailable = available;
    readEpoch++;
    notifyListeners();
  }

  final Object _testConfiguration = Object();

  @override
  ForegroundReadSession? guestHistorySession({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    final matches = inventory?.guests.where((row) => row.vmid == guest.vmid);
    if (active?.id != profileId ||
        generation != connectionGeneration ||
        matches == null ||
        matches.length != 1 ||
        matches.single.node != guest.node ||
        matches.single.kind != guest.kind ||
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

  GuestMetricSeries history(int vmid) => GuestMetricSeries(
    points: List.generate(
      7,
      (i) => GuestMetricPoint(
        timestamp: now.subtract(Duration(minutes: (6 - i) * 10)),
        cpuFraction: vmid == 101 ? 0.2 : 0.8,
        memoryFraction: vmid == 101 ? 0.4 : 0.6,
      ),
    ),
  );

  @override
  Future<GuestMetricSeries?> inspectGuestMetrics({
    required String profileId,
    required int generation,
    required Guest guest,
    required GuestMetricTimeframe timeframe,
  }) async {
    reads.add(guest.vmid);
    readNodes.add(guest.node);
    if (guest.vmid == 102 && pending != null) return pending!.future;
    return history(guest.vmid);
  }
}

void main() {
  const primary = Guest(
    node: 'pve1',
    vmid: 101,
    kind: 'qemu',
    name: 'Primary',
    status: 'running',
  );
  const peer = Guest(
    node: 'pve1',
    vmid: 102,
    kind: 'qemu',
    name: 'Peer',
    status: 'running',
  );

  const remote = Guest(
    node: 'pve2',
    vmid: 102,
    kind: 'qemu',
    name: 'Peer',
    status: 'running',
  );

  Future<_Controller> open(
    WidgetTester tester, {
    bool duplicate = false,
    bool crossNode = false,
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
        const Node(name: 'pve1', status: 'online'),
        if (crossNode) const Node(name: 'pve2', status: 'online'),
      ],
      guests: [primary, crossNode ? remote : peer, if (duplicate) peer],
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
        home: GuestPage(
          controller: controller,
          guest: primary,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (compact) {
      await tester.tap(find.byKey(const Key('guest-sections-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('guest-section-3')));
    } else {
      await tester.ensureVisible(find.byKey(const Key('guest-metrics-tab')));
      await tester.tap(find.byKey(const Key('guest-metrics-tab')));
    }
    await tester.pumpAndSettle();
    expect(controller.reads, isEmpty);
    final load = find.text('Load history');
    if (compact) {
      await tester.scrollUntilVisible(
        load,
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('guest-metrics-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(load);
    await tester.pumpAndSettle();
    expect(controller.reads, [101]);
    return controller;
  }

  Future<void> selectPeer(WidgetTester tester, {String node = 'pve1'}) async {
    await tester.tap(find.byKey(const Key('guest-comparison-peer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('guest-comparison-choice-102-$node')));
    await tester.pumpAndSettle();
  }

  testWidgets('peer read is explicit and timeframe change clears results', (
    tester,
  ) async {
    final controller = await open(tester);
    await selectPeer(tester);
    expect(controller.reads, [101]);
    await tester.tap(find.byKey(const Key('load-guest-comparison')));
    await tester.pumpAndSettle();
    expect(controller.reads, [101, 102]);
    expect(find.text('7 matched RRD samples'), findsOneWidget);
    expect(find.text('CPU 80.0% • memory 60.0%'), findsOneWidget);
    expect(find.text('VMID 102 • pve1'), findsOneWidget);
    await tester.tap(find.text('24 hours'));
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(controller.reads, [101, 102]);
  });

  testWidgets('ambiguous peer cannot be selected or fetched', (tester) async {
    final controller = await open(tester, duplicate: true);
    expect(find.byKey(const Key('guest-comparison-peer')), findsNothing);
    expect(controller.reads, [101]);
  });

  testWidgets('inventory refresh invalidates completed and delayed results', (
    tester,
  ) async {
    final controller = await open(tester);
    await selectPeer(tester);
    await tester.tap(find.byKey(const Key('load-guest-comparison')));
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsOneWidget);
    controller.inventory = Inventory(
      nodes: const [Node(name: 'pve1', status: 'online')],
      guests: const [primary, peer],
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(controller.reads, [101, 102]);
    controller.pending = Completer<GuestMetricSeries?>();
    await tester.tap(find.byKey(const Key('load-guest-comparison')));
    await tester.pump();
    expect(controller.reads, [101, 102, 102]);
    controller.inventory = Inventory(
      nodes: const [Node(name: 'pve1', status: 'online')],
      guests: const [primary, peer],
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    controller.pending!.complete(controller.history(102));
    await tester.pumpAndSettle();
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(
      find.text('Comparison unavailable. Refresh and try again.'),
      findsOneWidget,
    );
  });

  testWidgets('profile switch redacts a delayed peer response', (tester) async {
    final controller = await open(tester);
    await selectPeer(tester);
    controller.pending = Completer<GuestMetricSeries?>();
    await tester.tap(find.byKey(const Key('load-guest-comparison')));
    await tester.pump();
    expect(controller.reads, [101, 102]);
    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    controller.pending!.complete(controller.history(102));
    await tester.pumpAndSettle();
    expect(find.text('Guest unavailable'), findsOneWidget);
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(find.text('CPU 80.0% • memory 60.0%'), findsNothing);
  });

  testWidgets('guest charts and delayed remote history expire on read loss', (
    tester,
  ) async {
    final controller = await open(tester, crossNode: true);
    await selectPeer(tester, node: 'pve2');
    final pending = Completer<GuestMetricSeries?>();
    controller.pending = pending;
    await tester.tap(find.byKey(const Key('load-guest-comparison')));
    await tester.pump();
    expect(controller.readNodes, ['pve1', 'pve2']);
    controller.changeReadAccess(false);
    await tester.pumpAndSettle();
    expect(
      find.text('Reconnect or refresh the overview to load history.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('guest-metrics-coverage')), findsNothing);
    expect(find.byKey(const Key('guest-comparison-peer')), findsNothing);
    controller.changeReadAccess(true);
    await tester.pumpAndSettle();
    expect(controller.reads, [101, 102]);
    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    pending.complete(controller.history(102));
    await tester.pumpAndSettle();
    expect(controller.reads, [101, 102, 101]);
    expect(find.byKey(const Key('guest-metrics-coverage')), findsOneWidget);
    expect(find.text('7 matched RRD samples'), findsNothing);
    expect(find.text('CPU 80.0% • memory 60.0%'), findsNothing);
  });

  testWidgets('open guest sample table redacts when read access ends', (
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
    controller.changeReadAccess(true);
    await tester.pumpAndSettle();
    expect(samples, findsNothing);
    expect(controller.reads, [101]);
  });

  testWidgets('remote peer read is explicit and identifies both nodes', (
    tester,
  ) async {
    final controller = await open(tester, crossNode: true);
    await selectPeer(tester, node: 'pve2');
    expect(controller.readNodes, ['pve1']);
    await tester.tap(find.byKey(const Key('load-guest-comparison')));
    await tester.pumpAndSettle();
    expect(controller.readNodes, ['pve1', 'pve2']);
    expect(find.text('7 matched RRD samples'), findsOneWidget);
    expect(find.text('VMID 101 • pve1'), findsOneWidget);
    expect(find.text('VMID 102 • pve2'), findsOneWidget);
  });

  testWidgets('moved peer requires reselection before another GET', (
    tester,
  ) async {
    final controller = await open(tester, crossNode: true);
    await selectPeer(tester, node: 'pve2');
    controller.inventory = Inventory(
      nodes: const [
        Node(name: 'pve1', status: 'online'),
        Node(name: 'pve2', status: 'online'),
      ],
      guests: const [primary, peer],
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('load-guest-comparison')),
    );
    expect(button.onPressed, isNull);
    expect(controller.readNodes, ['pve1']);
    await selectPeer(tester);
    await tester.tap(find.byKey(const Key('load-guest-comparison')));
    await tester.pumpAndSettle();
    expect(controller.readNodes, ['pve1', 'pve1']);
    expect(find.text('7 matched RRD samples'), findsOneWidget);
  });

  testWidgets(
    'compact peer search expires when the reviewed inventory changes',
    (tester) async {
      addTearDown(tester.view.resetViewInsets);
      final controller = await open(tester, crossNode: true, compact: true);
      final metrics = find.descendant(
        of: find.byKey(const Key('guest-metrics-list')),
        matching: find.byType(Scrollable),
      );
      final picker = find.byKey(const Key('guest-comparison-peer'));
      await tester.scrollUntilVisible(picker, 140, scrollable: metrics);
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();

      final search = find.byKey(const Key('guest-comparison-search'));
      expect(
        tester.widget<TextField>(search).enableIMEPersonalizedLearning,
        isFalse,
      );
      await tester.enterText(search, 'unknown');
      tester.view.viewInsets = const FakeViewPadding(bottom: 255);
      await tester.pumpAndSettle();
      expect(find.text('No matching peer guests'), findsOneWidget);
      final choice = find.byKey(
        const ValueKey('guest-comparison-choice-102-pve2'),
      );
      await tester.enterText(search, ' PVE2 ');
      await tester.pumpAndSettle();
      expect(choice.hitTestable(), findsOneWidget);
      expect(find.text('VMID 102 • pve2'), findsOneWidget);
      expect(controller.readNodes, ['pve1']);
      expect(tester.takeException(), isNull);

      final before = controller.inventory!;
      controller.inventory = Inventory(
        nodes: before.nodes,
        guests: before.guests,
        fetchedAt: DateTime.now(),
      );
      controller.notifyListeners();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Peer selection expired'), findsOneWidget);
      expect(search, findsNothing);
      expect(choice, findsNothing);
      expect(controller.readNodes, ['pve1']);
      await tester.tap(find.byTooltip('Close peer picker'));
      await tester.pumpAndSettle();

      await selectPeer(tester, node: 'pve2');
      expect(controller.readNodes, ['pve1']);
      final compare = find.byKey(const Key('load-guest-comparison'));
      await tester.scrollUntilVisible(compare, 120, scrollable: metrics);
      await tester.pumpAndSettle();
      await tester.tap(compare);
      await tester.pumpAndSettle();
      expect(controller.readNodes, ['pve1', 'pve2']);
      expect(tester.takeException(), isNull);
    },
  );
}
