import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/maintenance_plan.dart';
import 'package:virthelm/core/models.dart';

const _migrate = MaintenanceNextStep.verifyMigration;
const _downtime = MaintenanceNextStep.coordinateDowntime;

Guest _guest(int vmid, {String node = 'source', bool template = false}) =>
    Guest(
      vmid: vmid,
      node: node,
      kind: vmid.isEven ? 'qemu' : 'lxc',
      name: 'Fixture $vmid',
      status: vmid.isEven ? 'running' : 'stopped',
      isTemplate: template,
    );

const _nodes = [
  Node(name: 'source', status: 'online'),
  Node(name: 'east', status: 'online'),
  Node(name: 'west', status: 'online'),
];

Inventory _inventory({
  List<Node> nodes = _nodes,
  List<Guest>? guests,
  int malformed = 0,
}) => Inventory(
  nodes: nodes,
  guests: guests ?? [_guest(101), _guest(100), _guest(102), _guest(105)],
  fetchedAt: DateTime.utc(2026),
  malformedGuestRecords: malformed,
);

ClusterStatusObservation _membership(List<String> names) =>
    ClusterStatusObservation.fromRows([
      {'type': 'cluster', 'id': 'cluster', 'nodes': names.length, 'quorate': 0},
      for (final name in names)
        {'type': 'node', 'id': 'node/$name', 'name': name, 'online': 1},
    ]);

void main() {
  test('equal destination totals do not hide per-workload swaps', () {
    final inventory = _inventory();
    final membership = _membership(['source', 'east', 'west']);
    final plan = MaintenancePlan.fromObservations(
      inventory,
      'source',
      cluster: membership,
    );
    final notes = <int, MaintenanceWorkloadDraft>{
      100: (nextStep: _migrate, destination: 'east'),
      101: (nextStep: _migrate, destination: 'west'),
      102: (nextStep: _downtime, destination: null),
    };
    final mark = MaintenanceWorksheetBaseline.capture(plan, notes)!;
    notes
      ..[100] = (nextStep: _migrate, destination: 'west')
      ..[101] = (nextStep: _migrate, destination: 'east');
    final review = mark.compare(
      MaintenancePlan.fromObservations(
        inventory,
        'source',
        cluster: membership,
      ),
      notes,
    )!;
    expect(review.changed, 2);
    expect(review.same, 1);
    expect(review.unrecorded, 1);
    expect(review.unresolved, 0);
    expect(review.unresolvedWorkloads, 0);
    expect(
      review.rows.map(
        (r) => (r.guest.vmid, r.before.destination, r.after.destination),
      ),
      [
        (100, 'east', 'west'),
        (101, 'west', 'east'),
        (102, null, null),
        (105, null, null),
      ],
    );
    expect(() => review.rows.clear(), throwsUnsupportedError);
  });

  test(
    'missing or ambiguous destinations never count as same or valid notes',
    () {
      final inventory = _inventory();
      final plan = MaintenancePlan.fromObservations(
        inventory,
        'source',
        cluster: _membership(['source', 'east', 'EAST', 'west']),
      );
      final review =
          MaintenanceWorksheetBaseline.capture(plan, {
            100: (nextStep: _migrate, destination: 'east'),
            101: (nextStep: _migrate, destination: null),
            102: (nextStep: _migrate, destination: 'west'),
            105: (nextStep: _downtime, destination: 'east'),
          })!.compare(plan, {
            100: (nextStep: _migrate, destination: 'east'),
            101: (nextStep: _migrate, destination: 'west'),
            102: (nextStep: _downtime, destination: null),
          })!;
      expect(review.unresolved, 2);
      expect(review.changed, 2);
      final [changed, cleared, ambiguous, incomplete] = review.rows;
      expect(ambiguous.before.destination, isNull);
      expect(ambiguous.before.withdrawn, isTrue);
      expect(incomplete.before.withdrawn, isFalse);
      expect(incomplete.after.destination, 'west');
      expect(changed.status, MaintenanceWorksheetChange.changed);
      expect(cleared.before.destination, isNull);
      expect(cleared.after.nextStep, MaintenanceNextStep.notRecorded);
    },
  );

  test('ambiguous workload rows are excluded, not silently equal', () {
    final plan = MaintenancePlan.fromObservations(
      _inventory(
        guests: [
          _guest(101),
          _guest(100),
          _guest(100, node: 'west', template: true),
          _guest(102, node: 'SOURCE '),
          _guest(103, template: true),
          _guest(104, node: 'west'),
        ],
      ),
      'source',
    );
    const orphan = {
      100: (nextStep: _downtime, destination: null),
      102: (nextStep: _downtime, destination: null),
      103: (nextStep: _downtime, destination: null),
      104: (nextStep: _downtime, destination: null),
    };
    expect(MaintenanceWorksheetBaseline.capture(plan, orphan), isNull);
    final base = MaintenanceWorksheetBaseline.capture(plan, {
      ...orphan,
      101: (nextStep: _downtime, destination: null),
    })!;
    final review = base.compare(plan, orphan)!;
    expect(review.unresolvedWorkloads, 2);
    expect(review.rows.map((r) => r.guest.vmid), [101]);
    expect(review.changed, 1);
  });

  test(
    'new membership or equivalent-looking inventory cannot reuse a mark',
    () {
      final inventory = _inventory();
      final membership = _membership(['source', 'east', 'west']);
      final notes = {100: (nextStep: _migrate, destination: 'east')};
      final mark = MaintenanceWorksheetBaseline.capture(
        MaintenancePlan.fromObservations(
          inventory,
          'source',
          cluster: membership,
        ),
        notes,
      )!;
      for (final current in [
        MaintenancePlan.fromObservations(inventory, 'source'),
        MaintenancePlan.fromObservations(
          inventory,
          'source',
          cluster: _membership(['source', 'east', 'west']),
        ),
        MaintenancePlan.fromObservations(
          _inventory(),
          'source',
          cluster: membership,
        ),
        MaintenancePlan.fromObservations(
          inventory,
          'east',
          cluster: membership,
        ),
      ]) {
        expect(mark.compare(current, notes), isNull);
      }
    },
  );

  test('refuses malformed or over-limit rosters and disputed sources', () {
    final notes = {100: (nextStep: _downtime, destination: null)};
    for (final inventory in [
      _inventory(malformed: 1),
      _inventory(
        nodes: [
          ..._nodes,
          const Node(name: 'SOURCE ', status: 'online'),
        ],
      ),
      _inventory(
        nodes: [
          ..._nodes,
          for (var i = 0; i < 1024; i++)
            Node(name: 'node-$i', status: 'online'),
        ],
      ),
      _inventory(
        nodes: [
          ..._nodes,
          Node(name: 'n' * 257, status: 'online'),
        ],
      ),
      _inventory(guests: [for (var i = 100; i <= 10100; i++) _guest(i)]),
    ]) {
      final plan = MaintenancePlan.fromObservations(inventory, 'source');
      expect(plan.canCompareWorksheet, isFalse);
      expect(MaintenanceWorksheetBaseline.capture(plan, notes), isNull);
    }
  });
}
