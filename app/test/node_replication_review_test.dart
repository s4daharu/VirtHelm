import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_replication_review.dart';
import 'package:virthelm/core/replication_configuration.dart';

Node n(String name) => Node(name: name, status: 'offline');
Guest g(int id, String node, {bool template = false}) => Guest(
  node: node,
  vmid: id,
  kind: 'lxc',
  name: 'private name',
  status: 'unknown',
  isTemplate: template,
);
Map<String, Object?> job(int id, String target) => {
  'id': '$id-0',
  'type': 'local',
  'guest': id,
  'jobnum': 0,
  'target': target,
  'source': 'alpha',
};
Inventory inv(List<Guest> guests, {List<Node>? nodes, int malformed = 0}) =>
    Inventory(
      nodes: nodes ?? [n('alpha'), n('beta')],
      guests: guests,
      fetchedAt: DateTime.utc(2026),
      malformedGuestRecords: malformed,
    );

void main() {
  test(
    'joins exact reported placement, never stored source; both is counted once',
    () {
      final cfg = ReplicationConfiguration.fromRows([
        job(101, 'beta'),
        job(102, 'alpha'),
        job(103, 'alpha'),
        job(104, 'beta'),
        job(105, 'beta'),
        job(106, 'alpha'),
        job(107, 'beta'),
      ]);
      final result = NodeReplicationReview.fromObservations(
        inv([
          g(101, 'alpha'),
          g(102, 'beta'),
          g(103, 'alpha'),
          g(104, 'beta'),
          g(107, 'alpha', template: true),
        ]),
        'alpha',
        cfg,
      )!;
      expect(result.entries.map((e) => e.job.guest), [101, 102, 106, 103]);
      expect(result.entries.map((e) => e.relation), [
        NodeJobRelation.guestHere,
        NodeJobRelation.targetHere,
        NodeJobRelation.targetHere,
        NodeJobRelation.both,
      ]);
      expect(result.entries.map((e) => e.guestNode), [
        'alpha',
        'beta',
        null,
        'alpha',
      ]);
      expect(result.unresolved, 2);
    },
  );
  test(
    'alias or duplicate inventory rows never establish placement or exact source',
    () {
      final cfg = ReplicationConfiguration.fromRows([
        job(101, 'beta'),
        job(102, 'alpha'),
        job(103, 'Beta'),
      ]);
      final duplicate = NodeReplicationReview.fromObservations(
        inv(
          [g(101, 'alpha'), g(101, 'beta'), g(102, ' ALPHA '), g(103, 'beta')],
          nodes: [n('alpha'), n('beta'), n(' BETA ')],
        ),
        'alpha',
        cfg,
      )!;
      expect(duplicate.entries.single.job.guest, 102);
      expect(duplicate.entries.single.guestNode, isNull);
      expect(duplicate.unresolved, 2);
      for (final nodes in [
        [n('ALPHA')],
        [n('alpha'), n('Alpha')],
        [n('alpha ')],
      ]) {
        expect(
          NodeReplicationReview.fromObservations(
            inv([], nodes: nodes),
            'alpha',
            cfg,
          ),
          isNull,
        );
      }
    },
  );
  test(
    'scan includes template and remote conflicts at the last supported row',
    () {
      final cfg = ReplicationConfiguration.fromRows([
        job(101, 'alpha'),
        job(102, 'ALPHA'),
      ]);
      final snapshot = inv([
        g(101, 'alpha'),
        g(102, 'beta'),
        ...List.filled(NodeReplicationReview.maxGuests - 3, g(900, 'beta')),
        g(101, 'beta', template: true),
      ]);
      final r = NodeReplicationReview.fromObservations(snapshot, 'alpha', cfg)!;
      expect(r.placementWithheld, isFalse);
      expect(r.entries.single.relation, NodeJobRelation.targetHere);
      expect(r.entries.single.guestNode, isNull);
      expect(r.unresolved, 1);
      expect(
        NodeReplicationReview.hasExactNode(
          inv(
            [],
            nodes: [
              n('alpha'),
              ...List.filled(NodeReplicationReview.maxNodes, n('other')),
            ],
          ),
          'alpha',
        ),
        isFalse,
      );
    },
  );
  test(
    'non-exact target cannot rule out a dependency when the guest is elsewhere',
    () {
      final cfg = ReplicationConfiguration.fromRows([
        job(101, 'localhost'),
        job(102, 'Unknown'),
        job(103, 'outside'),
      ]);
      final result = NodeReplicationReview.fromObservations(
        inv([g(101, 'beta'), g(102, 'beta'), g(103, 'beta')]),
        'alpha',
        cfg,
      )!;
      expect(result.entries, isEmpty);
      expect(result.unresolved, 2);
    },
  );
  test(
    'partial or over-limit inventory cannot silently establish any guest placement',
    () {
      final cfg = ReplicationConfiguration.fromRows([
        job(101, 'beta'),
        job(102, 'alpha'),
      ]);
      for (final snapshot in [
        inv([g(101, 'alpha'), g(102, 'alpha')], malformed: 1),
        inv(List.filled(NodeReplicationReview.maxGuests + 1, g(101, 'alpha'))),
      ]) {
        final result = NodeReplicationReview.fromObservations(
          snapshot,
          'alpha',
          cfg,
        )!;
        expect(result.placementWithheld, isTrue);
        expect(result.entries.single.relation, NodeJobRelation.targetHere);
        expect(result.entries.single.guestNode, isNull);
        expect(result.unresolved, 1);
      }
    },
  );
}
