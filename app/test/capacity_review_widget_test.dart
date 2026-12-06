import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/capacity_review.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/ui/capacity_review_section.dart';

void main() {
  final snapshot = Inventory(
    nodes: const [Node(name: 'pve1', status: 'online', mem: 95, maxMem: 100)],
    guests: const [],
    fetchedAt: DateTime.utc(2026, 11, 19),
  );

  Widget display({
    required bool trusted,
    bool storageCurrent = true,
    List<StoragePool> storages = const [],
    ValueChanged<CapacitySignal>? onOpen,
  }) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: CapacityReviewSection(
          inventory: snapshot,
          storages: storages,
          isTrusted: trusted,
          storageCurrent: storageCurrent,
          onOpen: onOpen,
        ),
      ),
    ),
  );

  testWidgets('fresh trusted metrics show review evidence, not an action', (
    tester,
  ) async {
    await tester.pumpWidget(display(trusted: true));
    expect(find.byKey(const Key('capacity-review')), findsOneWidget);
    expect(find.text('Node memory'), findsOneWidget);
    expect(find.text('pve1'), findsOneWidget);
    expect(find.textContaining('95.0% used in this snapshot'), findsOneWidget);
    expect(find.textContaining('No trend, forecast'), findsNothing);
    await tester.tap(find.text('Coverage and limits'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No trend, forecast'), findsOneWidget);
    expect(find.byType(ElevatedButton), findsNothing);
  });

  testWidgets(
    'missing storage does not hide current memory or show old storage',
    (tester) async {
      const storage = StoragePool(
        id: 'old-storage',
        node: 'pve1',
        type: 'dir',
        active: true,
        used: 98,
        total: 100,
      );
      await tester.pumpWidget(display(trusted: true, storages: [storage]));
      expect(find.text('old-storage on pve1'), findsOneWidget);
      await tester.pumpWidget(
        display(trusted: true, storageCurrent: false, storages: [storage]),
      );
      expect(find.text('Storage not assessed'), findsOneWidget);
      expect(find.text('Node memory'), findsOneWidget);
      expect(find.text('old-storage on pve1'), findsNothing);
      expect(find.text('Showing 1 elevated reading.'), findsOneWidget);
      await tester.pumpWidget(display(trusted: true, storages: [storage]));
      expect(find.text('Storage not assessed'), findsNothing);
      expect(find.text('old-storage on pve1'), findsOneWidget);
    },
  );

  testWidgets('tapping a shared storage reading retains its exact node', (
    tester,
  ) async {
    const poolA = StoragePool(
      id: 'shared',
      node: 'pve1',
      type: 'rbd',
      active: true,
      used: 98,
      total: 100,
    );
    const poolB = StoragePool(
      id: 'shared',
      node: 'pve2',
      type: 'rbd',
      active: true,
      used: 97,
      total: 100,
    );
    final tapped = <Object>[];
    await tester.pumpWidget(
      display(
        trusted: true,
        storages: [poolB, poolA],
        onOpen: (signal) => tapped.add(signal.target),
      ),
    );
    final link = find.byKey(const ValueKey('open-capacity-shared on pve1'));
    await tester.tap(link);
    expect(tapped.single, same(poolA));
    await tester.pumpWidget(
      display(
        trusted: true,
        storageCurrent: false,
        storages: [poolA, poolB],
        onOpen: (signal) => tapped.add(signal.target),
      ),
    );
    expect(link, findsNothing);
  });

  testWidgets('stale or incomplete input never produces apparent advice', (
    tester,
  ) async {
    await tester.pumpWidget(display(trusted: false));
    expect(find.textContaining('unavailable until a fresh'), findsOneWidget);
    expect(find.byKey(const Key('capacity-signal-0')), findsNothing);
    expect(find.byKey(const Key('capacity-review-coverage')), findsNothing);
  });

  testWidgets('missing measurements never imply all resources healthy', (
    tester,
  ) async {
    final missing = Inventory(
      nodes: const [Node(name: 'pve1', status: 'online')],
      guests: const [],
      fetchedAt: DateTime.utc(2026, 11, 19),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CapacityReviewSection(
            inventory: missing,
            storages: const [],
            isTrusted: true,
            storageCurrent: true,
          ),
        ),
      ),
    );
    expect(
      find.textContaining('No usable capacity measurements'),
      findsOneWidget,
    );
    expect(find.textContaining('Missing metrics must not'), findsOneWidget);
  });

  testWidgets(
    'capacity outcome and limits stay legible without overstating coverage',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final capped = Inventory(
        nodes: [
          for (var index = 0; index < 129; index++)
            Node(
              name: 'node-with-a-long-name-$index',
              status: 'online',
              mem: index == 0 ? null : 100,
              maxMem: 100,
            ),
        ],
        guests: const [],
        fetchedAt: DateTime.utc(2026, 12, 5),
      );
      Widget build(bool trusted) => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CapacityReviewSection(
              inventory: capped,
              storages: const [],
              isTrusted: trusted,
              storageCurrent: true,
            ),
          ),
        ),
      );
      await tester.pumpWidget(build(true));
      expect(find.text('Showing 5 elevated readings.'), findsOneWidget);
      expect(find.byKey(const Key('capacity-signal-4')), findsOneWidget);
      expect(find.byKey(const Key('capacity-signal-5')), findsNothing);
      final coverage = find.text('Coverage and limits');
      await tester.ensureVisible(coverage);
      await tester.pumpAndSettle();
      expect(
        find.text('127 measured • 1 missing or ambiguous • scan capped'),
        findsOneWidget,
      );
      await tester.tap(coverage);
      await tester.pumpAndSettle();
      expect(find.textContaining('Shows up to five readings'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(build(false));
      await tester.pumpAndSettle();
      expect(find.text('Current capacity unavailable'), findsOneWidget);
      expect(find.textContaining('node-with-a-long-name'), findsNothing);
      expect(coverage, findsNothing);
    },
  );
}
