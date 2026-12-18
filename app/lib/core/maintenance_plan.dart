import 'cluster_status.dart';
import 'ha_status.dart';
import 'models.dart';

enum MaintenanceNextStep {
  notRecorded('No next step noted'),
  verifyMigration('Verify migration separately'),
  coordinateDowntime('Coordinate downtime'),
  investigate('Investigate first');

  const MaintenanceNextStep(this.label);
  final String label;
}

typedef MaintenanceWorkloadDraft = ({
  MaintenanceNextStep nextStep,
  String? destination,
});

final class MaintenanceWorkloadGroup {
  const MaintenanceWorkloadGroup._(this.key, this.guests);

  final MaintenanceWorkloadDraft key;
  final List<Guest> guests;

  String get label => switch (key) {
    (nextStep: MaintenanceNextStep.verifyMigration, destination: final name?) =>
      'Nominated: $name',
    (nextStep: MaintenanceNextStep.verifyMigration, destination: null) =>
      'Migration without a current destination',
    _ => key.nextStep.label,
  };
}

/// These findings never authorize a move or claim that a node has capacity.
enum MaintenanceMembership {
  bothOnline,
  inventoryNotOnline,
  membershipNotOnline,
  unconfirmed,
}

class MaintenanceDestination {
  const MaintenanceDestination(this.node, this.membership);

  final Node node;
  final MaintenanceMembership membership;

  bool get canNominate => membership == MaintenanceMembership.bothOnline;

  ({int used, int total})? get reportedMemory {
    final used = node.mem;
    final total = node.maxMem;
    return used != null &&
            total != null &&
            total > 0 &&
            used >= 0 &&
            used <= total
        ? (used: used, total: total)
        : null;
  }
}

class MaintenancePlan {
  const MaintenancePlan._({
    required this.workloads,
    required this.destinations,
    required this.unresolvedWorkloads,
    required this.unresolvedNodes,
  });

  final List<Guest> workloads;
  final List<MaintenanceDestination> destinations;
  final int unresolvedWorkloads;
  final int unresolvedNodes;

  static String _nodeKey(String value) => value.trim().toLowerCase();

  /// Projects already authorized, current observations for manual planning only.
  /// Never treats absent membership, capacity or ACL evidence as favorable.
  factory MaintenancePlan.fromObservations(
    Inventory snapshot,
    String source, {
    ClusterStatusObservation? cluster,
  }) {
    final nodeGroups = <String, List<Node>>{};
    for (final node in snapshot.nodes) {
      (nodeGroups[_nodeKey(node.name)] ??= []).add(node);
    }
    final sourceRows = nodeGroups[_nodeKey(source)];
    final exactSource =
        Node.isExactTargetName(source) &&
        sourceRows?.length == 1 &&
        sourceRows!.single.name == source;

    final vmidCounts = <int, int>{};
    for (final guest in snapshot.guests) {
      vmidCounts.update(guest.vmid, (count) => count + 1, ifAbsent: () => 1);
    }
    final workloads = <Guest>[];
    var unresolvedWorkloads = 0;
    for (final guest in snapshot.guests) {
      if (guest.isTemplate || _nodeKey(guest.node) != _nodeKey(source)) {
        continue;
      }
      if (exactSource &&
          guest.node == source &&
          guest.vmid >= 100 &&
          guest.vmid <= 999999999 &&
          (guest.kind == 'qemu' || guest.kind == 'lxc') &&
          vmidCounts[guest.vmid] == 1) {
        workloads.add(guest);
      } else {
        unresolvedWorkloads++;
      }
    }
    workloads.sort((a, b) => a.vmid.compareTo(b.vmid));

    final membershipGroups = <String, List<ClusterStatusNode>>{};
    final completeMembership =
        cluster != null &&
        !cluster.overLimit &&
        !cluster.incomplete &&
        cluster.configuredNodes != null;
    if (completeMembership) {
      for (final member in cluster.nodes) {
        (membershipGroups[_nodeKey(member.name)] ??= []).add(member);
      }
    }
    final destinations = <MaintenanceDestination>[];
    var unresolvedNodes = 0;
    for (final entry in nodeGroups.entries) {
      if (entry.key == _nodeKey(source)) continue;
      final rows = entry.value;
      if (rows.length != 1 || !Node.isExactTargetName(rows.single.name)) {
        unresolvedNodes += rows.length;
        continue;
      }
      final node = rows.single;
      final matching = membershipGroups[entry.key];
      final member = matching?.length == 1 && matching!.single.name == node.name
          ? matching.single
          : null;
      destinations.add(
        MaintenanceDestination(
          node,
          node.status != 'online'
              ? MaintenanceMembership.inventoryNotOnline
              : switch (member?.online) {
                  true => MaintenanceMembership.bothOnline,
                  false => MaintenanceMembership.membershipNotOnline,
                  null => MaintenanceMembership.unconfirmed,
                },
        ),
      );
    }
    destinations.sort((a, b) => a.node.name.compareTo(b.node.name));
    return MaintenancePlan._(
      workloads: List.unmodifiable(workloads),
      destinations: List.unmodifiable(destinations),
      unresolvedWorkloads: unresolvedWorkloads,
      unresolvedNodes: unresolvedNodes,
    );
  }

  /// Project the notes onto this exact observed roster. Orphaned drafts are
  /// not evidence, and a withdrawn destination is never treated as nominated.
  List<MaintenanceWorkloadGroup> worksheet(
    Map<int, MaintenanceWorkloadDraft> drafts,
  ) {
    final available = {
      for (final entry in destinations)
        if (entry.canNominate) entry.node.name: entry,
    };
    final buckets = <MaintenanceWorkloadDraft, List<Guest>>{};
    for (final guest in workloads) {
      final note = drafts[guest.vmid];
      final step = note?.nextStep ?? MaintenanceNextStep.notRecorded;
      final target = step == MaintenanceNextStep.verifyMigration
          ? available[note?.destination]
          : null;
      final key = (nextStep: step, destination: target?.node.name);
      (buckets[key] ??= []).add(guest);
    }
    final result = <MaintenanceWorkloadGroup>[];
    void collect(MaintenanceNextStep step, MaintenanceDestination? target) {
      final key = (nextStep: step, destination: target?.node.name);
      final guests = buckets[key];
      if (guests != null) {
        result.add(MaintenanceWorkloadGroup._(key, List.unmodifiable(guests)));
      }
    }

    // Both input lists are already sorted and exclude disputed identities.
    for (final target in available.values) {
      collect(MaintenanceNextStep.verifyMigration, target);
    }
    for (final step in const [
      MaintenanceNextStep.verifyMigration,
      MaintenanceNextStep.coordinateDowntime,
      MaintenanceNextStep.investigate,
      MaintenanceNextStep.notRecorded,
    ]) {
      collect(step, null);
    }
    return List.unmodifiable(result);
  }

  /// An absent or relocated service is not evidence that a workload is unmanaged.
  static HaStatusEntry? exactHaService(Guest guest, HaStatusObservation? ha) {
    if (ha == null || ha.overLimit || ha.truncated || ha.omittedRows != 0) {
      return null;
    }
    final kind = switch (guest.kind) {
      'qemu' => 'vm',
      'lxc' => 'ct',
      _ => null,
    };
    if (kind == null) return null;
    final matches = ha.entries
        .where(
          (entry) =>
              entry.kind == HaEntryKind.service &&
              entry.guest == '$kind:${guest.vmid}',
        )
        .take(2)
        .toList();
    return matches.length == 1 && matches.single.node == guest.node
        ? matches.single
        : null;
  }
}
