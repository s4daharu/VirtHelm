import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_placement.dart';
import 'package:virthelm/core/models.dart';

Node node(String name) => Node(name: name, status: 'unknown');
Guest guest(
  int vmid,
  String node, {
  String kind = 'qemu',
  bool template = false,
}) => Guest(
  node: node,
  vmid: vmid,
  kind: kind,
  name: 'Guest $vmid',
  status: 'unknown',
  isTemplate: template,
);
Inventory inv(List<Node> nodes, List<Guest> guests) =>
    Inventory(nodes: nodes, guests: guests, fetchedAt: DateTime.utc(2026));

void main() {
  test(
    'groups only exact visible rows; templates count separately and unknown status is not placement evidence',
    () {
      final a = guest(101, 'east'),
          b = guest(102, 'west', kind: 'lxc', template: true),
          c = guest(103, 'east');
      final r = GuestPlacement.build(
        inv([node('west'), node('east')], [a, b, c]),
        [b, a],
      )!;
      expect(r.groups.map((g) => g.node), ['east', 'west']);
      expect(r.visibleCount, 2);
      expect(r.templateCount, 1);
      expect(r.groups.first.rows.single.target, same(a));
      expect(r.groups.last.rows.single.target, same(b));
      expect(GuestPlacement.build(inv([], []), [])!.groups, isEmpty);
    },
  );
  test(
    'does not open an ambiguous VMID, even when the conflicting row is filtered out',
    () {
      final a = guest(110, 'east'), b = guest(110, 'west', kind: 'lxc');
      final r = GuestPlacement.build(
        inv([node('east'), node('west')], [a, b]),
        [a],
      )!;
      expect(r.groups.single.rows.single.target, isNull);
      expect(r.groups.single.rows.single.reason, contains('VMID'));
    },
  );
  test(
    'missing nodes, aliases, placeholders, and malformed identities never become targets',
    () {
      final rows = [
        guest(120, 'missing'),
        guest(121, 'East'),
        guest(122, 'unknown'),
        guest(123, 'localhost'),
        guest(124, 'west', kind: 'other'),
        guest(1, 'west'),
      ];
      final r = GuestPlacement.build(
        inv([
          node('East'),
          node(' east '),
          node('unknown'),
          node('localhost'),
          node('west'),
        ], rows),
        rows,
      )!;
      expect(
        r.groups.expand((g) => g.rows).map((r) => r.target),
        everyElement(isNull),
      );
      expect(r.groups.last.node, isNull);
    },
  );
  test(
    'rejects foreign/repeated selection, incomplete evidence and oversized roster rather than presenting partial totals',
    () {
      final a = guest(105, 'east'), snapshot = inv([node('east')], [a]);
      expect(GuestPlacement.build(snapshot, [guest(105, 'east')]), isNull);
      expect(GuestPlacement.build(snapshot, [a, a]), isNull);
      expect(
        GuestPlacement.build(
          Inventory(
            nodes: snapshot.nodes,
            guests: [a],
            fetchedAt: snapshot.fetchedAt,
            malformedGuestRecords: 1,
          ),
          [a],
        ),
        isNull,
      );
      expect(
        GuestPlacement.build(
          Inventory(
            nodes: snapshot.nodes,
            guests: [a],
            fetchedAt: snapshot.fetchedAt,
            haLocationIdentitiesConsistent: false,
          ),
          [a],
        ),
        isNull,
      );
      expect(
        GuestPlacement.build(inv(List.filled(1025, node('x')), [a]), [a]),
        isNull,
      );
      expect(GuestPlacement.build(inv([], List.filled(10001, a)), [a]), isNull);
    },
  );
}
