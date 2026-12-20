import 'models.dart';
import 'task_temporal_context.dart';

/// Completed direct power workers for a *reported ID*, never a reconstructed
/// guest lifecycle. The eight worker/VMID contracts are pinned in docs/263.
final class GuestPowerTimeline {
  const GuestPowerTimeline._(
    this.observedAt,
    this.workers,
    this.limited, {
    this.unscannable = false,
  });

  final DateTime observedAt;
  final List<ObservedWorkerTimes> workers;
  final bool limited;
  final bool unscannable;

  static const sampleRadius = Duration(minutes: 15);

  /// Filter *after* corroborating the complete loaded collection: even a row
  /// outside this interval can dispute the identity of an in-window worker.
  GuestPowerTimeline? nearSample(DateTime sampleAt) {
    if (!validSampleTime(sampleAt, observedAt)) return null;
    final from = sampleAt.subtract(sampleRadius),
        to = sampleAt.add(sampleRadius);
    return GuestPowerTimeline._(
      observedAt,
      List.unmodifiable(
        workers.where(
          (w) => !w.endedAt.isBefore(from) && !w.startedAt.isAfter(to),
        ),
      ),
      limited,
      unscannable: unscannable,
    );
  }

  static bool validSampleTime(DateTime sampleAt, DateTime readAt) =>
      sampleAt.microsecondsSinceEpoch > 0 &&
      sampleAt.toUtc().year < 9999 &&
      readAt.toUtc().year < 9999 &&
      !sampleAt.isAfter(readAt);

  // PVE can return a warning or a failure to read the worker log instead
  // of the actual exit. Neither is a confirmed non-OK power outcome.
  static final _warnings = RegExp(r'^warnings\s*:');
  static bool _unconfirmedExit(RecentServerTask row) {
    if (!row.directPowerResultExact) return true;
    final exit = row.exitStatus;
    if (exit == null || exit.length > 500) return true;
    final lower = exit.toLowerCase();
    return lower == 'unexpected status' ||
        lower.startsWith('unable to get last line from task log') ||
        _warnings.hasMatch(lower);
  }

  static const _operations = {
    'qemu': {'qmstart', 'qmstop', 'qmshutdown', 'qmreboot'},
    'lxc': {'vzstart', 'vzstop', 'vzshutdown', 'vzreboot'},
  };

  static String? kindForOperation(String operation) {
    for (final entry in _operations.entries) {
      if (entry.value.contains(operation)) return entry.key;
    }
    return null;
  }

  static bool eligible(Inventory inventory, Guest guest) {
    if (inventory.malformedGuestRecords != 0 ||
        !inventory.haLocationIdentitiesConsistent ||
        inventory.nodes.length > 256 ||
        inventory.guests.length > 10000 ||
        guest.vmid < 100 ||
        guest.vmid > 999999999 ||
        !_operations.containsKey(guest.kind) ||
        !Node.isExactTargetName(guest.node) ||
        guest.node.trim() != guest.node ||
        guest.node.toLowerCase() == 'unknown') {
      return false;
    }
    bool nodeSeen = false, guestSeen = false;
    for (final node in inventory.nodes) {
      if (node.name.length > 256) return false;
      if (node.name.trim().toLowerCase() != guest.node.toLowerCase()) continue;
      if (nodeSeen || node.name != guest.node) return false;
      nodeSeen = true;
    }
    for (final entry in inventory.guests) {
      if (entry.vmid != guest.vmid) continue;
      if (guestSeen || !identical(entry, guest)) return false;
      guestSeen = true;
    }
    return nodeSeen && guestSeen;
  }

  static GuestPowerTimeline? fromHistory({
    required Inventory inventory,
    required Guest guest,
    required ReadCollection<RecentServerTask> history,
    required DateTime observedAt,
  }) {
    if (!eligible(inventory, guest) ||
        history.values.length > 60 ||
        observedAt.microsecondsSinceEpoch <= 0 ||
        observedAt.isBefore(inventory.fetchedAt)) {
      return null;
    }
    // A row the reader discarded could independently claim a retained
    // process (possibly under a different UPID). No subset can resolve it.
    if (history.omittedRecords > 0 || history.malformedRecords > 0) {
      return GuestPowerTimeline._(
        observedAt.toUtc(),
        const [],
        true,
        unscannable: true,
      );
    }
    final id = guest.vmid.toString();
    final supported = _operations[guest.kind]!;
    final claims = <WorkerProcessClaim, int>{};
    final input = [
      for (final row in history.values) (row, workerProcessClaim(row.upid)),
    ];
    for (final (_, claim) in input) {
      if (claim != null) claims.update(claim, (n) => n + 1, ifAbsent: () => 1);
    }
    final times = <ObservedWorkerTimes>[];
    var limited = !history.complete;
    for (final (row, claim) in input) {
      if (row.node != guest.node ||
          !supported.contains(row.operation) ||
          !row.isDone) {
        continue;
      }
      final fields = row.upid.length <= 512
          ? row.upid.split(':')
          : const <String>[];
      // Do not count a different guest's otherwise valid rows as evidence gaps.
      if (row.resourceId != id && (fields.length != 9 || fields[6] != id)) {
        continue;
      }
      if (claim == null ||
          claim.node != guest.node ||
          claims[claim] != 1 ||
          fields[6] != id ||
          row.resourceId != id ||
          !row.directPowerIdExact ||
          row.actor == null ||
          row.actor != fields[7]) {
        limited = true;
        continue;
      }
      final observed = observedWorkerTimes(
        row,
        observedAt,
        allowSameSecond: true,
      );
      if (observed == null) {
        limited = true;
      } else {
        times.add(
          _unconfirmedExit(row)
              ? (
                  startedAt: observed.startedAt,
                  endedAt: observed.endedAt,
                  operationLabel: observed.operationLabel,
                  result: TemporalWorkerResult.unknown,
                )
              : observed,
        );
      }
    }
    times.sort((a, b) {
      final start = b.startedAt.compareTo(a.startedAt);
      if (start != 0) return start;
      final end = b.endedAt.compareTo(a.endedAt);
      if (end != 0) return end;
      final label = a.operationLabel.compareTo(b.operationLabel);
      return label != 0 ? label : a.result.index.compareTo(b.result.index);
    });
    return GuestPowerTimeline._(
      observedAt.toUtc(),
      List.unmodifiable(times),
      limited,
    );
  }
}
