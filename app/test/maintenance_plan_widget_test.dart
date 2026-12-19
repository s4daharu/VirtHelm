import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/ha_status.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/replication_configuration.dart';
import 'package:virthelm/ui/node_maintenance_page.dart';
import 'package:virthelm/ui/theme.dart';

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    fail('Checklist must not store credentials');
  }

  @override
  Future<void> remove(String id) async {
    fail('Checklist must not remove credentials');
  }
}

class _MaintenanceController extends AppController {
  _MaintenanceController(ProfileRepository repository)
    : super(repository: repository);

  MaintenanceReviewScope? rendered;
  int clusterReads = 0;
  int haReads = 0;
  bool bothCandidatesOnline = false;
  Completer<ClusterStatusObservation?>? clusterGate;

  @override
  MaintenanceReviewScope? maintenanceReviewScope(String node) => rendered;

  @override
  Future<ClusterStatusObservation?> inspectClusterStatus(
    ClusterObservationSession session,
  ) async {
    clusterReads++;
    if (clusterGate case final gate?) return gate.future;
    return ClusterStatusObservation.fromRows([
      {'type': 'cluster', 'id': 'cluster', 'quorate': 0, 'nodes': 3},
      for (final node in ['alpha', 'beta', 'charlie'])
        {
          'type': 'node',
          'id': 'node/$node',
          'name': node,
          'online': node == 'charlie' && !bothCandidatesOnline ? 0 : 1,
        },
    ]);
  }

  @override
  Future<HaStatusObservation?> inspectHaStatus(
    ClusterObservationSession session,
  ) async {
    haReads++;
    throw const PveFailure('Fixture denied', status: 403);
  }
}

class _ReplicationMaintenanceController extends _MaintenanceController {
  _ReplicationMaintenanceController(super.repository);
  int replicationReads = 0;
  late FutureOr<ReplicationConfiguration> Function() read;
  @override
  ClusterObservationSession? get replicationConfigurationSession =>
      rendered?.session;
  @override
  Future<ReplicationConfiguration?> inspectReplicationConfiguration(
    ClusterObservationSession session,
  ) async {
    replicationReads++;
    return read();
  }
}

void main() {
  testWidgets(
    'same-frame cover and uncover retires an in-flight node dependency read',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = _ReplicationMaintenanceController(
        ProfileRepository(prefs, _Vault()),
      );
      addTearDown(c.dispose);
      final scope = (
        session: (
          connection: (
            profileId: 'scope',
            generation: 1,
            networkEpoch: 0,
            authEpoch: 0,
            configuration: Object(),
          ),
          foregroundEpoch: 0,
        ),
        inventory: Inventory(
          nodes: const [Node(name: 'alpha', status: 'online')],
          guests: const [],
          fetchedAt: DateTime.utc(2026),
        ),
        node: 'alpha',
      );
      c.rendered = scope;
      final gate = Completer<ReplicationConfiguration>();
      c.read = () => gate.future;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: NodeMaintenancePage(controller: c, scope: scope),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.byKey(const Key('open-node-replication'));
      await tester.scrollUntilVisible(
        entry.hitTestable(),
        130,
        scrollable: find.descendant(
          of: find.byKey(const Key('maintenance-review-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(entry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.replicationReads, 1);
      final refresh = tester
          .widget<RefreshIndicator>(
            find.ancestor(
              of: find.byKey(const Key('replication-configuration-list')),
              matching: find.byType(RefreshIndicator),
            ),
          )
          .onRefresh;
      unawaited(
        nav.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Cover')),
          ),
        ),
      );
      nav.currentState!.pop();
      gate.complete(
        ReplicationConfiguration.fromRows([
          {
            'type': 'local',
            'guest': 108,
            'jobnum': 0,
            'id': '108-0',
            'target': 'alpha',
          },
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Return to the node'), findsOneWidget);
      expect(find.text('Job 108-0'), findsNothing);
      await refresh();
      expect(c.replicationReads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'node replication dependencies open only by request, clear old evidence and never retarget',
    (tester) async {
      tester.view.physicalSize = const Size(320, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = _ReplicationMaintenanceController(
        ProfileRepository(prefs, _Vault()),
      );
      addTearDown(c.dispose);
      final scope = (
        session: (
          connection: (
            profileId: 'scope',
            generation: 1,
            networkEpoch: 0,
            authEpoch: 0,
            configuration: Object(),
          ),
          foregroundEpoch: 0,
        ),
        inventory: Inventory(
          nodes: const [Node(name: 'alpha', status: 'online')],
          guests: const [
            Guest(
              node: 'alpha',
              vmid: 100,
              kind: 'qemu',
              name: 'private',
              status: 'running',
            ),
          ],
          fetchedAt: DateTime.utc(2026),
        ),
        node: 'alpha',
      );
      c.rendered = scope;
      final gate = Completer<ReplicationConfiguration>();
      final value = ReplicationConfiguration.fromRows([
        {
          'id': '100-0',
          'guest': 100,
          'jobnum': 0,
          'type': 'local',
          'target': 'beta',
          'disable': 1,
          'source': 'raw-marker',
        },
      ]);
      c.read = () => switch (c.replicationReads) {
        1 => throw const PveFailure('private failure', status: 403),
        2 => value,
        _ => gate.future,
      };
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodeMaintenancePage(controller: c, scope: scope),
        ),
      );
      await tester.pumpAndSettle();
      expect(c.replicationReads, 0);
      final entry = find.byKey(const Key('open-node-replication'));
      await tester.scrollUntilVisible(
        entry.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('maintenance-review-list')),
          matching: find.byType(Scrollable),
        ),
      );
      final launch = tester.widget<OutlinedButton>(entry).onPressed!;
      launch();
      launch();
      await tester.pumpAndSettle();
      expect(c.replicationReads, 1);
      expect(find.textContaining('Access denied'), findsOneWidget);
      expect(find.textContaining('private failure'), findsNothing);
      final reload = find.byTooltip('Reload replication configuration');
      await tester.tap(reload);
      await tester.pumpAndSettle();
      final list = find.descendant(
        of: find.byKey(const Key('replication-configuration-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Job 100-0').hitTestable(),
        110,
        scrollable: list,
      );
      expect(find.text('Disable flag: set'), findsOneWidget);
      expect(find.textContaining('raw-marker'), findsNothing);
      expect(tester.takeException(), isNull);
      launch();
      await tester.tap(reload);
      await tester.pump();
      expect(find.text('Job 100-0'), findsNothing);
      c.rendered = (
        session: scope.session,
        inventory: Inventory(
          nodes: scope.inventory.nodes,
          guests: scope.inventory.guests,
          fetchedAt: DateTime.utc(2026),
        ),
        node: 'alpha',
      );
      c.notifyListeners();
      c.rendered = scope;
      c.notifyListeners();
      gate.complete(value);
      await tester.pumpAndSettle();
      expect(find.textContaining('Return to the node'), findsOneWidget);
      expect(find.text('Job 100-0'), findsNothing);
      expect(c.replicationReads, 3);
      expect(c.clusterReads, 1);
      expect(c.haReads, 1);
      expect(prefs.getKeys(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'worksheet drops expired data and ignores callbacks from covered and old views',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _MaintenanceController(
        ProfileRepository(prefs, _Vault()),
      );
      addTearDown(controller.dispose);
      final scope = (
        session: (
          connection: (
            profileId: 'scope',
            generation: 1,
            networkEpoch: 0,
            authEpoch: 0,
            configuration: Object(),
          ),
          foregroundEpoch: 0,
        ),
        inventory: Inventory(
          nodes: const [Node(name: 'alpha', status: 'online')],
          guests: const [
            Guest(
              node: 'alpha',
              vmid: 100,
              kind: 'qemu',
              name: 'Only source VM',
              status: 'unknown',
            ),
          ],
          fetchedAt: DateTime.utc(2026),
        ),
        node: 'alpha',
      );
      controller.rendered = scope;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: NodeMaintenancePage(controller: controller, scope: scope),
        ),
      );
      await tester.pumpAndSettle();
      final launcher = tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.view_list_outlined),
          )
          .onPressed!;
      launcher();
      await tester.pumpAndSettle();
      final group = tester
          .widget<ListTile>(find.byKey(const Key('worksheet-step-notRecorded')))
          .onTap!;
      nav.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Other view')),
        ),
      );
      await tester.pumpAndSettle();
      group();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Only source VM'), findsNothing);
      group();
      await tester.pumpAndSettle();
      expect(find.text('Only source VM'), findsOneWidget);
      controller.rendered = null;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      controller.rendered = scope;
      controller.notifyListeners();
      launcher();
      group();
      await tester.pumpAndSettle();
      expect(find.text('Only source VM'), findsNothing);
      expect(
        find.textContaining('This review is no longer current'),
        findsOneWidget,
      );
      expect(controller.clusterReads, 1);
      expect(controller.haReads, 1);
      expect(prefs.getKeys(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'maintenance checklist drafts next steps with scoped, independently unknown evidence',
    (tester) async {
      tester.view.physicalSize = const Size(320, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _MaintenanceController(
        ProfileRepository(prefs, _Vault()),
      );
      addTearDown(controller.dispose);
      final scope = (
        session: (
          connection: (
            profileId: 'fixture',
            generation: 1,
            networkEpoch: 0,
            authEpoch: 0,
            configuration: Object(),
          ),
          foregroundEpoch: 0,
        ),
        inventory: Inventory(
          nodes: const [
            Node(name: 'alpha', status: 'online'),
            Node(name: 'beta', status: 'online'),
            Node(name: 'charlie', status: 'online'),
          ],
          guests: const [
            Guest(
              node: 'alpha',
              vmid: 101,
              kind: 'qemu',
              name: 'Database fixture',
              status: 'running',
            ),
            Guest(
              node: 'alpha',
              vmid: 200,
              kind: 'lxc',
              name: 'Container fixture',
              status: 'unknown',
            ),
            Guest(
              node: 'alpha',
              vmid: 350,
              kind: 'qemu',
              name: 'Template fixture',
              status: 'stopped',
              isTemplate: true,
            ),
            Guest(
              node: 'beta',
              vmid: 555,
              kind: 'qemu',
              name: 'Other node fixture',
              status: 'stopped',
            ),
          ],
          fetchedAt: DateTime.utc(2026, 12, 17),
        ),
        node: 'alpha',
      );
      controller.rendered = scope;
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark, highContrast: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodeMaintenancePage(controller: controller, scope: scope),
        ),
      );
      await tester.pumpAndSettle();
      final scroll = find
          .descendant(
            of: find.byKey(const Key('maintenance-review-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> show(Finder finder, {double delta = 135}) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            delta,
            scrollable:
                find
                    .byKey(const Key('maintenance-review-list'))
                    .evaluate()
                    .isEmpty
                ? find.byType(Scrollable).first
                : scroll,
          );
        }
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        expect(finder.hitTestable(), findsOneWidget);
      }

      Future<void> tap(Finder finder, {double delta = 135}) async {
        await show(finder, delta: delta);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      final checklist = find.text('Workload checklist');
      await show(checklist);
      final db = find.byKey(const PageStorageKey('maintenance-workload-101'));
      await tap(db);
      final nextStep = find.byKey(const Key('maintenance-next-step-101'));
      await tap(nextStep);
      await tap(find.text('Verify migration separately').last);
      final candidate = find.byKey(const Key('maintenance-destination-101'));
      await tap(candidate);
      expect(tester.getSize(candidate).height, greaterThanOrEqualTo(48));
      expect(find.text('charlie'), findsNothing);
      await tap(find.text('beta').last);
      await show(find.text('Destination memory: not reported.'));
      expect(
        find.text('Per-workload permissions: not checked.'),
        findsOneWidget,
      );
      expect(find.text('HA evidence: access denied.'), findsOneWidget);
      await show(find.text('1 of 2 workloads have a next step.'), delta: -135);
      expect(find.text('Template fixture'), findsNothing);
      expect(find.text('Other node fixture'), findsNothing);
      expect(controller.clusterReads, 1);
      expect(controller.haReads, 1);
      expect(prefs.getKeys(), isEmpty);

      final worksheet = find.byTooltip('Open destination worksheet');
      final staleReload = tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.refresh_rounded),
          )
          .onPressed!;
      final stalePull = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh;
      await tap(worksheet);
      staleReload();
      await stalePull();
      await tester.pumpAndSettle();
      expect(controller.clusterReads, 1);
      expect(controller.haReads, 1);
      expect(find.text('Destination worksheet'), findsOneWidget);
      final group = find.text('Nominated: beta');
      await tap(group);
      expect(find.text('Database fixture'), findsOneWidget);
      expect(find.text('Container fixture'), findsNothing);
      expect(find.textContaining('Destination memory:'), findsNothing);
      // Navigation within the worksheet does not reload server evidence.
      expect(controller.clusterReads, 1);
      expect(controller.haReads, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await show(group);
      await tap(find.text('No next step noted'));
      expect(find.text('Container fixture'), findsOneWidget);
      expect(find.text('Database fixture'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await show(group);
      final oldOpenGroup = tester
          .widget<ListTile>(find.byKey(const Key('worksheet-nominated-beta')))
          .onTap!;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      oldOpenGroup();
      await tester.pumpAndSettle();
      expect(find.text('Destination worksheet'), findsNothing);

      await tester.tap(find.byTooltip('Reload maintenance evidence'));
      await tester.pumpAndSettle();
      await show(find.text('1 of 2 workloads have a next step.'));
      await show(candidate);
      expect(find.text('No destination noted'), findsOneWidget);
      await tap(worksheet);
      expect(find.text('Nominated: beta'), findsNothing);
      await show(find.text('Migration without a current destination'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await show(candidate);
      expect(controller.clusterReads, 2);
      expect(controller.haReads, 2);

      final switchScope = tester
          .widget<DropdownButton<String>>(candidate)
          .onChanged!;
      await tap(find.byKey(const Key('maintenance-clear-checklist')));
      switchScope('beta');
      await tester.pumpAndSettle();
      await show(find.text('0 of 2 workloads have a next step.'), delta: -135);
      expect(find.text('Clear checklist'), findsNothing);
      await tap(nextStep);
      await tap(find.text('Verify migration separately').last);
      await tap(candidate);
      expect(find.text('beta'), findsOneWidget);
      controller.rendered = null;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      switchScope('beta');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This review is no longer current'),
        findsOneWidget,
      );
      expect(checklist, findsNothing);
      expect(candidate, findsNothing);
      expect(find.text('beta'), findsNothing);
      expect(prefs.getKeys(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'compares local per-workload notes at large text and retires them on reload or scope loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = _MaintenanceController(ProfileRepository(prefs, _Vault()))
        ..bothCandidatesOnline = true;
      addTearDown(c.dispose);
      final nav = GlobalKey<NavigatorState>();
      final scope = (
        session: (
          connection: (
            profileId: 'fixture',
            generation: 1,
            networkEpoch: 0,
            authEpoch: 0,
            configuration: Object(),
          ),
          foregroundEpoch: 0,
        ),
        inventory: Inventory(
          nodes: const [
            Node(name: 'alpha', status: 'online'),
            Node(name: 'beta', status: 'online'),
            Node(name: 'charlie', status: 'online'),
          ],
          guests: const [
            Guest(
              node: 'alpha',
              vmid: 101,
              kind: 'qemu',
              name: 'DB fixture',
              status: 'running',
            ),
            Guest(
              node: 'alpha',
              vmid: 102,
              kind: 'lxc',
              name: 'Cache fixture',
              status: 'stopped',
            ),
          ],
          fetchedAt: DateTime.utc(2026),
        ),
        node: 'alpha',
      );
      c.rendered = scope;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          theme: virthelmTheme(Brightness.dark, highContrast: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          onGenerateRoute: (_) => NodeMaintenanceRoute(
            builder: (_) => NodeMaintenancePage(controller: c, scope: scope),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> show(Finder finder) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            140,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder finder) async {
        await show(finder);
        expect(finder.hitTestable(), findsOneWidget);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> choose(
        int vmid,
        String node, {
        bool initialize = false,
      }) async {
        final workload = find.byKey(
          PageStorageKey('maintenance-workload-$vmid'),
        );
        await show(workload);
        final nextStep = find.byKey(Key('maintenance-next-step-$vmid'));
        if (nextStep.evaluate().isEmpty) await tap(workload);
        if (initialize) {
          await tap(nextStep);
          await tap(find.text('Verify migration separately').last);
        }
        await tap(find.byKey(Key('maintenance-destination-$vmid')));
        await tap(find.text(node).last);
      }

      final worksheet = find.byTooltip('Open destination worksheet');
      final mark = find.byKey(const Key('maintenance-mark-plan-a'));
      final compare = find.byKey(const Key('maintenance-compare-plans'));
      await choose(101, 'beta', initialize: true);
      await choose(102, 'charlie', initialize: true);
      await tap(worksheet);
      final staleMark = tester.widget<OutlinedButton>(mark).onPressed!;
      await tap(mark);
      expect(compare, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await choose(101, 'charlie');
      await choose(102, 'beta');
      await tap(worksheet);
      staleMark();
      await tester.pumpAndSettle();
      final staleCompare = tester.widget<OutlinedButton>(compare).onPressed!;
      await tap(compare);
      expect(find.text('Compare plans'), findsOneWidget);
      expect(find.textContaining('2 different'), findsOneWidget);
      final row = find.byKey(const Key('maintenance-plan-row-101'));
      await tester.scrollUntilVisible(
        row,
        140,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(of: row, matching: find.text('Plan A: Nominated beta')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text('Plan B: Nominated charlie'),
        ),
        findsOneWidget,
      );
      final row2 = find.byKey(const Key('maintenance-plan-row-102'));
      await tester.scrollUntilVisible(
        row2,
        140,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(
          of: row2,
          matching: find.text('Plan A: Nominated charlie'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row2,
          matching: find.text('Plan B: Nominated beta'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(c.clusterReads, 1);
      expect(c.haReads, 1);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final compareBeforeCover = tester
          .widget<OutlinedButton>(compare)
          .onPressed!;
      nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const SizedBox.shrink()),
      );
      nav.currentState!.pop();
      compareBeforeCover();
      await tester.pumpAndSettle();
      expect(compare, findsNothing);
      expect(mark, findsOneWidget);
      await tap(mark);
      final compareBeforeDiscard = tester
          .widget<OutlinedButton>(compare)
          .onPressed!;
      await tap(find.byKey(const Key('maintenance-discard-plan-a')));
      await tap(mark);
      compareBeforeDiscard();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('maintenance-plan-comparison')),
        findsNothing,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final gate = Completer<ClusterStatusObservation?>();
      c.clusterGate = gate;
      await tap(find.byTooltip('Reload maintenance evidence'));
      staleCompare();
      await tester.pumpAndSettle();
      expect(find.text('Compare plans'), findsNothing);
      gate.complete(null);
      await tester.pumpAndSettle();
      await tap(worksheet);
      expect(compare, findsNothing);
      await tap(mark);
      await tap(compare);
      expect(
        find.textContaining('2 with an incomplete nomination'),
        findsOneWidget,
      );
      c.rendered = null;
      c.notifyListeners();
      c.rendered = scope;
      c.notifyListeners();
      staleCompare();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This review is no longer current'),
        findsOneWidget,
      );
      expect(find.textContaining('Plan A:'), findsNothing);
      expect(c.clusterReads, 2);
      expect(c.haReads, 2);
      expect(prefs.getKeys(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
