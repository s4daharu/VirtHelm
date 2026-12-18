import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/ha_status.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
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

  @override
  MaintenanceReviewScope? maintenanceReviewScope(String node) => rendered;

  @override
  Future<ClusterStatusObservation?> inspectClusterStatus(
    ClusterObservationSession session,
  ) async {
    clusterReads++;
    return ClusterStatusObservation.fromRows([
      {'type': 'cluster', 'id': 'cluster', 'quorate': 0, 'nodes': 3},
      for (final node in ['alpha', 'beta', 'charlie'])
        {
          'type': 'node',
          'id': 'node/$node',
          'name': node,
          'online': node == 'charlie' ? 0 : 1,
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

void main() {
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
}
