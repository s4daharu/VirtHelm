import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/ha_guest_locations.dart';
import 'package:virthelm/core/ha_status.dart';
import 'package:virthelm/core/models.dart';

void main() {
  Node n(String name) => Node(name: name, status: 'unknown');
  Guest g(int id, String node, {String kind = 'qemu', bool template = false}) =>
      Guest(
        vmid: id,
        kind: kind,
        node: node,
        name: 'private workload',
        status: 'unknown',
        isTemplate: template,
      );
  Map<String, dynamic> s(String sid, [String? node]) => {
    'type': 'service',
    'id': 'service:$sid',
    'sid': sid,
    'node': ?node,
  };
  HaGuestLocations? review(
    List<Object?> ha,
    List<Guest> guests, {
    List<Node>? nodes,
    int malformed = 0,
  }) => HaGuestLocations.compare(
    HaStatusObservation.fromRows(ha),
    Inventory(
      nodes: nodes ?? [n('a'), n('b')],
      guests: guests,
      malformedGuestRecords: malformed,
      fetchedAt: DateTime.utc(2026),
    ),
  );
  test(
    'compares only exact service types, unique numeric IDs and corroborated node names',
    () {
      final r = review(
        [
          s('vm:1', 'b'),
          s('ct:2', 'a'),
          s('vm:3', 'a'),
          s('vm:4'),
          s('ct:5', 'a'),
        ],
        [
          g(1, 'a'),
          g(2, 'a', kind: 'lxc'),
          g(3, 'a', template: true),
          g(4, 'a'),
          g(5, 'a'),
          g(6, 'a'),
        ],
      )!;
      final bySid = {for (final row in r.rows) row.sid: row};
      expect(
        bySid.keys,
        unorderedEquals(['vm:1', 'ct:2', 'vm:3', 'vm:4', 'ct:5']),
      );
      expect(
        (
          bySid['vm:1']!.haNode,
          bySid['vm:1']!.inventoryNode,
          bySid['vm:1']!.relation,
        ),
        ('b', 'a', HaLocationRelation.different),
      );
      expect(bySid['ct:2']!.relation, HaLocationRelation.same);
      for (final id in ['vm:3', 'vm:4', 'ct:5']) {
        expect(bySid[id]!.relation, HaLocationRelation.unresolved);
        expect(bySid[id]!.inventoryNode, isNull);
      }
    },
  );
  test(
    'cross-kind HA claims, duplicate inventory IDs, absent and rewritten or colliding nodes remain unknown',
    () {
      final r = review(
        [
          s('vm:1', 'a'),
          s('ct:1', 'a'),
          s('vm:2', 'b'),
          s('vm:3', 'c'),
          s('vm:4', 'LocalHost'),
          s('vm:5', 'a'),
          s('vm:6', 'd'),
          s('vm:7', 'unknown'),
        ],
        [
          g(1, 'b'),
          g(2, 'b'),
          g(2, 'a', kind: 'lxc'),
          g(3, 'b'),
          g(4, 'b'),
          g(5, 'b'),
          g(7, 'b'),
        ],
        nodes: [n('a'), n(' A '), n('b'), n('LocalHost'), n('unknown')],
      )!;
      expect(r.rows, hasLength(8));
      for (final row in r.rows) {
        expect(row.relation, HaLocationRelation.unresolved);
        expect(row.haNode, isNull);
        expect(row.inventoryNode, isNull);
      }
    },
  );
  test('contradictory raw resource IDs cannot corroborate a node or guest', () {
    final nodes = <Map<String, dynamic>>[
      {'type': 'node', 'id': 'node/a', 'node': 'a'},
      {'type': 'node', 'id': 'node/b', 'node': 'b'},
    ];
    final guest = <String, dynamic>{
      'type': 'qemu',
      'id': 'qemu/101',
      'vmid': 101,
      'node': 'a',
    };
    final ha = HaStatusObservation.fromRows([s('vm:101', 'b')]);
    final valid = Inventory.fromResources([...nodes, guest]);
    expect(
      HaGuestLocations.compare(ha, valid)!.rows.single.relation,
      HaLocationRelation.different,
    );
    for (final rows in [
      [
        ...nodes,
        {...guest, 'id': 'qemu/102'},
      ],
      [
        ...nodes,
        {...guest, 'id': 'lxc/101'},
      ],
      [
        ...nodes,
        {...guest, 'id': null},
      ],
      [
        {...nodes[0], 'id': 'node/b'},
        nodes[1],
        guest,
      ],
      [
        {'type': 'node', 'id': 'a'},
        nodes[1],
        guest,
      ],
      [
        ...nodes,
        guest,
        {'type': 'storage', 'id': 'lxc/101'},
      ],
    ]) {
      final inventory = Inventory.fromResources(rows);
      expect(
        inventory.malformedGuestRecords,
        0,
      ); // Ordinary inventory stays independent.
      expect(inventory.guests.single.vmid, 101);
      expect(HaGuestLocations.compare(ha, inventory), isNull);
    }
  });
  test('partial and over-budget sources disable the whole comparison', () {
    expect(review([s('vm:1', 'a'), null], [g(1, 'a')]), isNull);
    expect(review([s('vm:1', 'a'), s('vm:1', 'b')], [g(1, 'a')]), isNull);
    expect(review(List.filled(513, s('vm:1', 'a')), [g(1, 'a')]), isNull);
    expect(review(List.filled(1025, null), []), isNull);
    expect(review([s('vm:1', 'a')], [g(1, 'a')], malformed: 1), isNull);
    expect(review([], List.filled(10001, g(1, 'a'))), isNull);
    expect(review([], [], nodes: List.filled(1025, n('a'))), isNull);
    expect(review([], [], nodes: [n('x' * 257)]), isNull);
    expect(review([], [g(1, 'a')])!.rows, isEmpty);
  });
}
