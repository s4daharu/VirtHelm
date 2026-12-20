import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/starred_resources.dart';

void main() {
  const west = Node(name: 'west', status: 'online'),
      east = Node(name: 'east', status: 'online');
  Guest guest({
    String kind = 'qemu',
    String node = 'west',
    int id = 101,
    String name = 'DB',
  }) => Guest(kind: kind, node: node, vmid: id, name: name, status: 'running');
  Inventory snapshot({
    List<Node> nodes = const [east, west],
    List<Guest> guests = const [],
    int malformed = 0,
    bool consistent = true,
  }) => Inventory(
    fetchedAt: DateTime.utc(2026),
    nodes: nodes,
    guests: guests,
    malformedGuestRecords: malformed,
    haLocationIdentitiesConsistent: consistent,
  );

  test(
    'only exact current saved identities match; moves, retypes and case do not rebind',
    () {
      final g = guest();
      final match = StarredResources.from(
        snapshot(guests: [g]),
        {'west', 'WEST', 'missing'},
        {'qemu:west:101', 'lxc:west:101', 'qemu:east:101'},
      )!;
      expect(match.rows, [same(west), same(g)]);
      expect(match.unavailable, 4);
      expect(StarredResources.from(snapshot(), {}, {})!.rows, isEmpty);
      expect(
        StarredResources.from(snapshot(nodes: []), {'west'}, {})!.unavailable,
        1,
      );
    },
  );

  test(
    'partial lists, duplicate aliases/VMIDs, unknown owners, and unsafe sizes withhold all totals',
    () {
      final a = guest();
      for (final i in [
        snapshot(malformed: 1),
        snapshot(consistent: false),
        snapshot(nodes: [west, west]),
        snapshot(
          nodes: [
            west,
            const Node(name: 'West', status: 'online'),
          ],
        ),
        snapshot(
          nodes: [const Node(name: ' west', status: 'online')],
        ),
        snapshot(
          nodes: [const Node(name: 'unknown', status: 'online')],
        ),
        snapshot(
          guests: [
            a,
            guest(node: 'east', kind: 'lxc'),
          ],
        ),
        snapshot(guests: [guest(node: 'absent')]),
        snapshot(guests: [guest(kind: 'bad')]),
        snapshot(guests: [guest(id: 99)]),
        snapshot(nodes: List.filled(1025, west)),
        snapshot(guests: List.filled(10001, a)),
      ]) {
        expect(StarredResources.from(i, {'west'}, {'qemu:west:101'}), isNull);
      }
      for (final key in [
        '',
        'qemu:west:0101',
        'qemu:west:101\n',
        'lxc::101',
        'lxc:west:1000000000',
        'qemu:localhost:101',
      ]) {
        expect(StarredResources.from(snapshot(), {}, {key}), isNull);
      }
    },
  );

  test(
    'unsafe names fall back to exact kind, VMID and node; ordinary non-Latin labels survive',
    () {
      expect(
        StarredResources.label(guest(name: 'கதை')),
        'QEMU 101 · கதை · west',
      );
      for (final name in [
        '',
        'a\nb',
        'a\u202eb',
        'a\u200bb',
        'a\ud800b',
        'x' * 129,
      ]) {
        expect(StarredResources.label(guest(name: name)), 'QEMU 101 · west');
      }
    },
  );
}
