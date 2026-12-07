import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/incident_center.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/incident_center_tab.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/storage_page.dart';

const _profile = ConnectionProfile(
  id: 'lab',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid',
);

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

  int epoch = 0;
  bool storageCurrent = true;
  List<CockpitIncident>? fixtureIncidents;

  @override
  List<CockpitIncident> get incidents => fixtureIncidents ?? super.incidents;

  @override
  ForegroundReadSession get incidentDetailSession => (
    foregroundEpoch: epoch,
    connection: (
      profileId: _profile.id,
      generation: connectionGeneration,
      networkEpoch: 0,
      authEpoch: 0,
      configuration: _profile,
    ),
  );

  @override
  ForegroundReadSession? storageHistorySession({
    required String profileId,
    required int generation,
    required StoragePool storage,
  }) => storageCurrent ? incidentDetailSession : null;
}

Inventory _inventory({bool duplicate = false}) => Inventory.fromResources([
  {'type': 'node', 'node': 'pve1', 'status': 'offline'},
  {'type': 'node', 'node': 'pve2', 'status': 'online'},
  {'type': 'qemu', 'node': 'pve1', 'vmid': 101, 'status': 'running'},
  if (duplicate)
    {'type': 'lxc', 'node': 'pve2', 'vmid': 101, 'status': 'running'},
]);

CockpitIncident _rule({int? vmid, String? storageId}) => CockpitIncident(
  key: 'rule:fixture',
  severity: CockpitIncidentSeverity.warning,
  source: CockpitIncidentSource.rule,
  title: 'Fixture rule',
  detail: 'Synthetic incident',
  observedAt: DateTime.now(),
  node: 'pve1',
  guestKind: vmid == null ? null : 'qemu',
  guestVmid: vmid,
  storageId: storageId,
);

Future<_Controller> _controller(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1450);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final controller =
      _Controller(
          ProfileRepository(await SharedPreferences.getInstance(), _Vault()),
        )
        ..active = _profile
        ..inventory = _inventory();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _mount(WidgetTester tester, _Controller controller) =>
    tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) =>
              Scaffold(body: IncidentCenterTab(controller: controller)),
        ),
      ),
    );

Finder _tile(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(ListTile));

void main() {
  testWidgets('current node link opens the exact displayed node', (
    tester,
  ) async {
    final controller = await _controller(tester);
    await _mount(tester, controller);
    await tester.tap(_tile('Node pve1 is offline'));
    await tester.pumpAndSettle();
    final page = tester.widget<NodePage>(find.byType(NodePage));
    expect(identical(page.node, controller.inventory!.nodes.first), isTrue);
  });

  testWidgets(
    'old session and replaced node row cannot inherit an existing tap',
    (tester) async {
      final controller = await _controller(tester);
      await _mount(tester, controller);
      final tile = _tile('Node pve1 is offline');
      final initial = tester.widget<ListTile>(tile).onTap!;
      controller.epoch++;
      initial();
      await tester.pumpAndSettle();
      expect(find.byType(NodePage), findsNothing);
      await _mount(tester, controller);
      final replacement = tester.widget<ListTile>(tile).onTap!;
      controller.inventory = _inventory();
      replacement();
      await tester.pumpAndSettle();
      expect(find.byType(NodePage), findsNothing);
    },
  );

  testWidgets(
    'duplicate VMID across nodes and kinds disables only the detail link',
    (tester) async {
      final controller = await _controller(tester)
        ..fixtureIncidents = [_rule(vmid: 101)];
      await _mount(tester, controller);
      expect(tester.widget<ListTile>(_tile('Fixture rule')).onTap, isNotNull);
      controller.inventory = _inventory(duplicate: true);
      // Reject existing callbacks even before the invalidated view rebuilds.
      tester.widget<ListTile>(_tile('Fixture rule')).onTap!();
      await _mount(tester, controller);
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(tester.widget<ListTile>(_tile('Fixture rule')).onTap, isNull);
      expect(
        find.byKey(const Key('incident-triage-action-rule:fixture')),
        findsOneWidget,
      );
    },
  );

  testWidgets('shared storage opens on the incident node only while observed', (
    tester,
  ) async {
    final controller = await _controller(tester)
      ..fixtureIncidents = [_rule(storageId: 'shared')]
      ..storages = const [
        StoragePool(node: 'pve2', id: 'shared', type: 'dir'),
        StoragePool(node: 'pve1', id: 'shared', type: 'dir'),
      ];
    await _mount(tester, controller);
    final tile = _tile('Fixture rule');
    final oldTap = tester.widget<ListTile>(tile).onTap!;
    controller.storageCurrent = false;
    oldTap();
    await _mount(tester, controller);
    await tester.pumpAndSettle();
    expect(find.byType(StoragePage), findsNothing);
    expect(tester.widget<ListTile>(tile).onTap, isNull);
    controller.storageCurrent = true;
    await _mount(tester, controller);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final page = tester.widget<StoragePage>(find.byType(StoragePage));
    expect(page.storage.node, 'pve1');
    expect(page.storage.id, 'shared');
  });
}
