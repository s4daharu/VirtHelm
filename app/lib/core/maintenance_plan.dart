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
    required this._snapshot,
    required this._source,
    required this._cluster,
    required this._exactSource,
    required this.workloads,
    required this.destinations,
    required this.unresolvedWorkloads,
    required this.unresolvedNodes,
  });

  final Inventory _snapshot;
  final String _source;
  final ClusterStatusObservation? _cluster;
  final bool _exactSource;
  final List<Guest> workloads;
  final List<MaintenanceDestination> destinations;
  final int unresolvedWorkloads;
  final int unresolvedNodes;

  /// Bound the new comparison independently of the existing checklist.
  bool get canCompareWorksheet =>
      _exactSource &&
      _snapshot.malformedGuestRecords == 0 &&
      _snapshot.nodes.length <= 1024 &&
      _snapshot.guests.length <= 10000 &&
      _snapshot.nodes.every((node) => node.name.length <= 256);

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
      snapshot: snapshot,
      source: source,
      cluster: cluster,
      exactSource: exactSource,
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

enum MaintenanceWorksheetChange {
  changed('Different notes'),
  unresolved('Destination nomination incomplete'),
  same('Same recorded note'),
  unrecorded('Neither plan has a note');

  const MaintenanceWorksheetChange(this.label);
  final String label;
}

typedef MaintenanceWorksheetNote = ({
  MaintenanceNextStep nextStep,
  String? destination,
  bool withdrawn,
});

typedef MaintenanceWorksheetRow = ({
  Guest guest,
  MaintenanceWorksheetNote before,
  MaintenanceWorksheetNote after,
  MaintenanceWorksheetChange status,
});

const MaintenanceWorksheetNote _unrecordedNote = (
  nextStep: MaintenanceNextStep.notRecorded,
  destination: null,
  withdrawn: false,
);

Set<String> _nominatableNodes(MaintenancePlan plan) => {
  for (final target in plan.destinations)
    if (target.canNominate) target.node.name,
};

MaintenanceWorksheetNote _worksheetNote(
  MaintenanceWorkloadDraft? draft,
  Set<String> targets,
) {
  final step = draft?.nextStep ?? MaintenanceNextStep.notRecorded;
  final nomination = step == MaintenanceNextStep.verifyMigration
      ? draft?.destination
      : null;
  final confirmed = nomination != null && targets.contains(nomination);
  return (
    nextStep: step,
    destination: confirmed ? nomination : null,
    withdrawn: nomination != null && !confirmed,
  );
}

/// A frozen set of local notes, not an earlier cluster observation.
final class MaintenanceWorksheetBaseline {
  const MaintenanceWorksheetBaseline._(this._plan, this._notes);

  final MaintenancePlan _plan;
  final Map<int, MaintenanceWorksheetNote> _notes;

  static MaintenanceWorksheetBaseline? capture(
    MaintenancePlan plan,
    Map<int, MaintenanceWorkloadDraft> drafts,
  ) {
    if (!plan.canCompareWorksheet || drafts.isEmpty) return null;
    final targets = _nominatableNodes(plan);
    final notes = <int, MaintenanceWorksheetNote>{};
    for (final guest in plan.workloads) {
      final note = _worksheetNote(drafts[guest.vmid], targets);
      if (note.nextStep != MaintenanceNextStep.notRecorded) {
        notes[guest.vmid] = note;
      }
    }
    return notes.isEmpty
        ? null
        : MaintenanceWorksheetBaseline._(plan, Map.unmodifiable(notes));
  }

  MaintenanceWorksheetComparison? compare(
    MaintenancePlan current,
    Map<int, MaintenanceWorkloadDraft> drafts,
  ) {
    if (!current.canCompareWorksheet ||
        !identical(_plan._snapshot, current._snapshot) ||
        _plan._source != current._source ||
        !identical(_plan._cluster, current._cluster) ||
        _plan.workloads.length != current.workloads.length ||
        _plan.unresolvedWorkloads != current.unresolvedWorkloads) {
      return null;
    }
    for (var i = 0; i < current.workloads.length; i++) {
      if (!identical(_plan.workloads[i], current.workloads[i])) return null;
    }
    final targets = _nominatableNodes(current);
    final buckets = {
      for (final status in MaintenanceWorksheetChange.values)
        status: <MaintenanceWorksheetRow>[],
    };
    // The same accepted inventory and exact source identify each workload.
    // Guest IDs are unique across that inventory, including other nodes.
    for (final guest in current.workloads) {
      final before = _notes[guest.vmid] ?? _unrecordedNote;
      final after = _worksheetNote(drafts[guest.vmid], targets);
      final MaintenanceWorksheetChange status;
      if ((before.nextStep == MaintenanceNextStep.verifyMigration &&
              before.destination == null) ||
          (after.nextStep == MaintenanceNextStep.verifyMigration &&
              after.destination == null)) {
        status = MaintenanceWorksheetChange.unresolved;
      } else if (before != after) {
        status = MaintenanceWorksheetChange.changed;
      } else if (before == _unrecordedNote) {
        status = MaintenanceWorksheetChange.unrecorded;
      } else {
        status = MaintenanceWorksheetChange.same;
      }
      buckets[status]!.add((
        guest: guest,
        before: before,
        after: after,
        status: status,
      ));
    }
    return MaintenanceWorksheetComparison._(
      rows: List.unmodifiable(buckets.values.expand((rows) => rows)),
      changed: buckets[MaintenanceWorksheetChange.changed]!.length,
      same: buckets[MaintenanceWorksheetChange.same]!.length,
      unrecorded: buckets[MaintenanceWorksheetChange.unrecorded]!.length,
      unresolved: buckets[MaintenanceWorksheetChange.unresolved]!.length,
      unresolvedWorkloads: current.unresolvedWorkloads,
    );
  }
}

final class MaintenanceWorksheetComparison {
  const MaintenanceWorksheetComparison._({
    required this.rows,
    required this.changed,
    required this.same,
    required this.unrecorded,
    required this.unresolved,
    required this.unresolvedWorkloads,
  });

  final List<MaintenanceWorksheetRow> rows;
  final int changed;
  final int same;
  final int unrecorded;
  final int unresolved;
  final int unresolvedWorkloads;
}
