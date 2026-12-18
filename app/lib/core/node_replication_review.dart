import 'models.dart';
import 'replication_configuration.dart';

enum NodeJobRelation {
  guestHere('Guest observed here'),
  targetHere('Configured target here'),
  both('Guest and configured target both here');

  const NodeJobRelation(this.label);
  final String label;
}

typedef NodeJobObservation = ({
  ReplicationJobConfiguration job,
  NodeJobRelation relation,
  String? guestNode,
});

/// A join of two separate observations, not a check of where any replica exists.
final class NodeReplicationReview {
  const NodeReplicationReview._(
    this.entries,
    this.unresolved,
    this.placementWithheld,
  );
  static const maxNodes = 1024;
  static const maxGuests = 10000;
  final List<NodeJobObservation> entries;

  /// Other jobs with unknown placement, not jobs proven unrelated.
  final int unresolved;
  final bool placementWithheld;

  static bool hasExactNode(Inventory snapshot, String node) {
    if (!Node.isExactTargetName(node) ||
        node.trim() != node ||
        snapshot.nodes.length > maxNodes) {
      return false;
    }
    final key = node.toLowerCase();
    var claims = 0;
    var exact = false;
    for (final row in snapshot.nodes) {
      if (row.name.length > 256) return false;
      if (row.name.trim().toLowerCase() != key) continue;
      claims++;
      exact = row.name == node;
    }
    return exact && claims == 1;
  }

  static NodeReplicationReview? fromObservations(
    Inventory snapshot,
    String node,
    ReplicationConfiguration config,
  ) {
    if (!hasExactNode(snapshot, node)) return null;
    final nodeCounts = <String, int>{};
    final nodeNames = <String>{};
    for (final n in snapshot.nodes) {
      final key = n.name.trim().toLowerCase();
      nodeCounts.update(key, (n) => n + 1, ifAbsent: () => 1);
      if (n.name == n.name.trim() && Node.isExactTargetName(n.name)) {
        nodeNames.add(n.name);
      }
    }
    final placementWithheld =
        snapshot.guests.length > maxGuests ||
        snapshot.malformedGuestRecords != 0;
    final guestNodes = <int, String?>{};
    if (!placementWithheld) {
      final ids = {for (final row in config.entries) row.guest};
      for (final g in snapshot.guests) {
        if (!ids.contains(g.vmid)) continue;
        final exact =
            !guestNodes.containsKey(g.vmid) &&
            !g.isTemplate &&
            (g.kind == 'qemu' || g.kind == 'lxc') &&
            nodeNames.contains(g.node) &&
            nodeCounts[g.node.toLowerCase()] == 1;
        guestNodes[g.vmid] = exact ? g.node : null;
      }
    }
    var unresolved = 0;
    final groups = {
      for (final relation in NodeJobRelation.values)
        relation: <NodeJobObservation>[],
    };
    for (final job in config.entries) {
      final location = guestNodes[job.guest];
      final targetHere = job.target == node;
      final guestHere = location == node;
      if (!targetHere && !guestHere) {
        // An alias, placeholder or case variant is not evidence of a different node.
        if (location == null ||
            !Node.isExactTargetName(job.target) ||
            job.target.toLowerCase() == node.toLowerCase()) {
          unresolved++;
        }
        continue;
      }
      final relation = guestHere && targetHere
          ? NodeJobRelation.both
          : guestHere
          ? NodeJobRelation.guestHere
          : NodeJobRelation.targetHere;
      groups[relation]!.add((
        job: job,
        relation: relation,
        guestNode: location,
      ));
    }
    return NodeReplicationReview._(
      List.unmodifiable(groups.values.expand((g) => g)),
      unresolved,
      placementWithheld,
    );
  }
}
