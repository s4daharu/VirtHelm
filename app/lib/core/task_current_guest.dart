import 'guest_power_timeline.dart';
import 'models.dart';
import 'task_temporal_context.dart';

/// Exact current ID candidate, not a claim about which guest existed when
/// the worker ran. No worker identifiers, account names, logs, or exit text
/// are retained in this projection.
final class TaskCurrentGuest {
  const TaskCurrentGuest._(
    this.guest,
    this.workerStartedAt,
    this.workerEndedAt,
    this.historyObservedAt,
    this.inventoryObservedAt,
  );

  final Guest guest;
  final DateTime workerStartedAt;
  final DateTime workerEndedAt;
  final DateTime historyObservedAt;
  final DateTime inventoryObservedAt;

  static final _canonicalId = RegExp(r'^[1-9][0-9]{2,8}$');
  static final _unsafeName = RegExp(
    r'[\p{Default_Ignorable_Code_Point}\p{Cc}\p{Cs}\p{Zl}\p{Zp}]',
    unicode: true,
  );

  String? get guestDisplayName {
    final name = guest.name;
    return name.isEmpty ||
            name.length > 128 ||
            name.trim() != name ||
            _unsafeName.hasMatch(name)
        ? null
        : name;
  }

  static TaskCurrentGuest? fromHistory({
    required String node,
    required String upid,
    required ReadCollection<RecentServerTask> history,
    required Inventory inventory,
    required DateTime observedAt,
  }) {
    if (!Node.isExactTargetName(node) ||
        history.values.length > 60 ||
        history.malformedRecords != 0 ||
        history.omittedRecords != 0 ||
        inventory.guests.length > 10000 ||
        observedAt.microsecondsSinceEpoch <= 0 ||
        observedAt.isBefore(inventory.fetchedAt)) {
      return null;
    }
    final claim = workerProcessClaim(upid);
    if (claim == null || claim.node != node) return null;
    final folded = node.toLowerCase();
    bool alias(String label) =>
        label != node && label.trim().toLowerCase() == folded;
    RecentServerTask? selected;
    var count = 0;
    for (final row in history.values) {
      final raw = row.upid;
      if (alias(row.node)) return null;
      if (raw.length <= 512 && raw.startsWith('UPID:')) {
        final offset = raw.indexOf(':', 5);
        if (offset > 5 && alias(raw.substring(5, offset))) return null;
      }
      if (workerProcessClaim(raw) == claim) {
        count++;
        if (count > 1) return null;
        if (row.node == node && raw == upid) selected = row;
      }
    }
    if (selected == null) return null;

    final fields = upid.split(':');
    final op = selected.operation;
    final kind = GuestPowerTimeline.kindForOperation(op);
    final rawId = selected.resourceId;
    if (kind == null ||
        rawId == null ||
        !_canonicalId.hasMatch(rawId) ||
        !selected.directPowerIdExact ||
        rawId != fields[6] ||
        selected.actor == null ||
        selected.actor != fields[7]) {
      return null;
    }
    final worker = observedWorkerTimes(
      selected,
      observedAt,
      allowSameSecond: true,
    );
    if (worker == null) return null;

    final vmid = int.parse(rawId);
    final guest = inventory.guests.where((g) => g.vmid == vmid).firstOrNull;
    // This pre-existing strict policy also rejects any duplicate VMID in
    // another kind/node, aliased node names, and partial guest inventories.
    if (guest == null ||
        guest.kind != kind ||
        guest.node != node ||
        guest.isTemplate ||
        !GuestPowerTimeline.eligible(inventory, guest)) {
      return null;
    }
    return TaskCurrentGuest._(
      guest,
      worker.startedAt,
      worker.endedAt,
      observedAt.toUtc(),
      inventory.fetchedAt.toUtc(),
    );
  }
}
