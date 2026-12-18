import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/ha_status.dart';
import 'package:virthelm/core/maintenance_plan.dart';
import 'package:virthelm/core/models.dart';

const _sample = Guest(
  node: 'source',
  vmid: 100,
  kind: 'qemu',
  name: 'Fixture',
  status: 'running',
);

Map<String, Object> _member(String name, {bool online = true}) => {
  'type': 'node',
  'id': 'node/$name',
  'name': name,
  'online': online,
};

ClusterStatusObservation _membership(List<Object> members, {int? count}) =>
    ClusterStatusObservation.fromRows([
      {'type': 'cluster', 'id': 'cluster', 'quorate': 0, 'nodes': ?count},
      ...members,
    ]);

Map<String, String> _ha(String kind, {String node = 'source'}) => {
  'type': 'service',
  'id': 'service:$kind:100',
  'sid': '$kind:100',
  'node': node,
  'crm_state': 'started',
};

void main() {
  test(
    'worksheet groups exact current workloads, never stale destinations',
    () {
      Guest guest(int id) => Guest(
        node: 'source',
        vmid: id,
        kind: 'lxc',
        name: 'fixture',
        status: 'stopped',
      );
      final inventory = Inventory(
        nodes: const [
          Node(name: 'source', status: 'online'),
          Node(name: 'target', status: 'online', mem: 10, maxMem: 100),
        ],
        guests: [
          for (final id in [120, 101, 100, 103, 104, 105, 106, 120]) guest(id),
        ],
        fetchedAt: DateTime.utc(2026),
      );
      final members = [_member('source'), _member('target')];
      final plan = MaintenancePlan.fromObservations(
        inventory,
        'source',
        cluster: _membership(members, count: 2),
      );
      final notes = <int, MaintenanceWorkloadDraft>{
        for (final id in [100, 101, 120, 999])
          id: (
            nextStep: MaintenanceNextStep.verifyMigration,
            destination: 'target',
          ),
        103: (
          nextStep: MaintenanceNextStep.verifyMigration,
          destination: 'TARGET',
        ),
        104: (nextStep: MaintenanceNextStep.investigate, destination: 'target'),
        105: (
          nextStep: MaintenanceNextStep.coordinateDowntime,
          destination: null,
        ),
      };
      Map<String, List<int>> summarize(MaintenancePlan p) => {
        for (final g in p.worksheet(notes))
          g.label: [for (final guest in g.guests) guest.vmid],
      };
      expect(summarize(plan), {
        'Nominated: target': [100, 101],
        'Migration without a current destination': [103],
        'Coordinate downtime': [105],
        'Investigate first': [104],
        'No next step noted': [106],
      });
      expect(plan.unresolvedWorkloads, 2);
      expect(summarize(MaintenancePlan.fromObservations(inventory, 'source')), {
        'Migration without a current destination': [100, 101, 103],
        'Coordinate downtime': [105],
        'Investigate first': [104],
        'No next step noted': [106],
      });
    },
  );

  test(
    'ambiguous source/workload identities cannot receive checklist rows',
    () {
      const duplicates = [
        Guest(
          node: 'source',
          vmid: 200,
          kind: 'lxc',
          name: 'Fixture',
          status: 'stopped',
        ),
        Guest(
          node: 'other',
          vmid: 200,
          kind: 'qemu',
          name: 'Fixture',
          status: 'stopped',
        ),
        Guest(
          node: 'source ',
          vmid: 300,
          kind: 'qemu',
          name: 'Fixture',
          status: 'unknown',
        ),
        Guest(
          node: 'source',
          vmid: 350,
          kind: 'qemu',
          name: 'Template',
          status: 'stopped',
          isTemplate: true,
        ),
      ];
      final now = DateTime.utc(2026);
      final plan = MaintenancePlan.fromObservations(
        Inventory(
          nodes: const [Node(name: 'source', status: 'online')],
          guests: const [_sample, ...duplicates],
          fetchedAt: now,
        ),
        'source',
      );
      expect(plan.workloads, [_sample]);
      expect(plan.unresolvedWorkloads, 2);
      final disputed = MaintenancePlan.fromObservations(
        Inventory(
          nodes: const [
            Node(name: 'source', status: 'online'),
            Node(name: 'SOURCE ', status: 'online'),
          ],
          guests: const [_sample],
          fetchedAt: now,
        ),
        'source',
      );
      expect(disputed.workloads, isEmpty);
      expect(disputed.unresolvedWorkloads, 1);
    },
  );

  test(
    'nomination requires both exact online observations, not a quorum claim',
    () {
      final snapshot = Inventory(
        nodes: const [
          Node(name: 'source', status: 'online'),
          Node(name: 'other', status: 'online', mem: 0, maxMem: 1024),
          Node(name: 'offline', status: 'offline'),
          Node(name: 'conflict', status: 'online'),
          Node(name: 'no-member', status: 'online', mem: 2048, maxMem: 1024),
          Node(name: 'dupe', status: 'online'),
          Node(name: 'DUPE ', status: 'online'),
          Node(name: 'localhost', status: 'online'),
        ],
        guests: const [_sample],
        fetchedAt: DateTime.utc(2026),
      );
      final plan = MaintenancePlan.fromObservations(
        snapshot,
        'source',
        cluster: _membership([
          _member('source'),
          _member('other'),
          _member('offline'),
          _member('conflict', online: false),
        ], count: 4),
      );
      final byName = {
        for (final node in plan.destinations) node.node.name: node,
      };
      expect(plan.unresolvedNodes, 3);
      expect(byName['other']!.membership, MaintenanceMembership.bothOnline);
      expect(byName['other']!.reportedMemory, (used: 0, total: 1024));
      expect(
        byName['offline']!.membership,
        MaintenanceMembership.inventoryNotOnline,
      );
      expect(
        byName['conflict']!.membership,
        MaintenanceMembership.membershipNotOnline,
      );
      expect(
        byName['no-member']!.membership,
        MaintenanceMembership.unconfirmed,
      );
      expect(byName['no-member']!.reportedMemory, isNull);

      for (final cluster in [
        null,
        _membership([_member('source'), _member('other')]),
        _membership([_member('source'), _member('other')], count: 3),
        _membership([
          _member('source'),
          _member('other'),
          _member('OTHER'),
        ], count: 3),
        _membership([_member('source'), _member('OTHER')], count: 2),
      ]) {
        final result = MaintenancePlan.fromObservations(
          snapshot,
          'source',
          cluster: cluster,
        );
        expect(result.destinations.where((node) => node.canNominate), isEmpty);
      }
    },
  );

  test(
    'HA must match workload kind, VMID, and placement in whole evidence',
    () {
      expect(
        MaintenancePlan.exactHaService(
          _sample,
          HaStatusObservation.fromRows([_ha('vm')]),
        )?.observedState,
        'started',
      );
      for (final rows in [
        [_ha('ct')],
        [_ha('vm', node: 'moved')],
        [_ha('vm'), _ha('vm', node: 'moved')],
        [_ha('vm'), null],
      ]) {
        expect(
          MaintenancePlan.exactHaService(
            _sample,
            HaStatusObservation.fromRows(rows),
          ),
          isNull,
        );
      }
    },
  );
}
