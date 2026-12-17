import 'models.dart';
import 'task_audit.dart';

typedef PowerBatchSession = ({String profileId, int generation});

/// An observed task result and a reconciled guest state are separate evidence.
enum PowerBatchStage {
  excluded,
  reviewed,
  running,
  awaitingInventory,
  succeeded,
  failed,
  unknown,
}

final class _Row {
  _Row(this.stage);
  PowerBatchStage stage;
  TaskIdentity? task;
  OperationOutcome? outcome;

  void uncertainTask() {
    outcome = OperationOutcome.unknown;
    stage = PowerBatchStage.unknown;
  }
}

/// A one-use ticket for only those guests terminal before a read began.
final class PowerInventoryRead {
  PowerInventoryRead._(this._startedAt, this._targets);
  final DateTime _startedAt;
  final List<Guest> _targets;
}

/// Pure, transient evidence reducer. It neither grants permission nor sends,
/// schedules, retries, or unlocks an operation. Keep one instance per review.
final class PowerBatchOutcomes {
  PowerBatchOutcomes({
    required this.session,
    required this.action,
    required Map<Guest, GuestPowerReviewFinding> review,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (session.profileId.trim().isEmpty ||
        session.generation < 0 ||
        review.isEmpty ||
        review.length > 10 ||
        review.keys.map((guest) => guest.vmid).toSet().length !=
            review.length) {
      throw ArgumentError('Expected a session and one to ten distinct VMIDs.');
    }
    for (final entry in review.entries) {
      final guest = entry.key;
      final eligible =
          entry.value == GuestPowerReviewFinding.checkedMatch &&
          (guest.kind == 'qemu' || guest.kind == 'lxc') &&
          Node.isExactTargetName(guest.node) &&
          guest.vmid > 0 &&
          guest.vmid <= 999999999 &&
          action.allowedFor(guest);
      _rows[guest] = _Row(
        eligible ? PowerBatchStage.reviewed : PowerBatchStage.excluded,
      );
    }
  }

  final PowerBatchSession session;
  final GuestAction action;
  final DateTime Function() _clock;
  final _rows = Map<Guest, _Row>.identity();
  PowerInventoryRead? _read;

  PowerBatchStage? stage(Guest target) => _rows[target]?.stage;
  OperationOutcome? taskOutcome(Guest target) => _rows[target]?.outcome;

  static final _warnings = RegExp(r'^warnings\s*:');

  // taskIdentity checks the exact node, field layout and hex digits.
  // PVE permits a ninth hex digit in the process start field on long uptimes.
  static final _unsafeActor = RegExp(r'[\s/\x00-\x1f\x7f]');

  TaskIdentity? _worker(Guest guest, String? receipt) {
    if (receipt == null) return null;
    final task = taskIdentity(guest.node, receipt);
    if (task == null) return null;
    final fields = receipt.split(':');
    final kind = guest.kind == 'qemu' ? 'qm' : 'vz';
    if (fields[2].length != 8 ||
        (fields[3].length != 8 && fields[3].length != 9) ||
        fields[4].length != 8 ||
        fields[5] != '$kind${action.apiAction}' ||
        fields[6] != guest.vmid.toString() ||
        fields[7].contains(_unsafeActor)) {
      return null;
    }
    return task;
  }

  /// Consumes one reported receipt. Null means the outcome is ambiguous.
  void recordReceipt(PowerBatchSession source, Guest target, String? upid) {
    final row = _rows[target];
    if (source != session ||
        row == null ||
        row.stage != PowerBatchStage.reviewed) {
      return;
    }
    row.task = _worker(target, upid);
    if (row.task == null) {
      row.uncertainTask();
      return;
    }
    row.stage = PowerBatchStage.running;
    row.outcome = OperationOutcome.running;
  }

  // UPID's log-reading sentinels assert no definitive exit. PVE warnings
  // are not errors, but this fixture only corroborates an unambiguous OK.
  static bool _ambiguousExit(String exit) {
    final text = exit.toLowerCase();
    return const {
          'unknown',
          'running',
          'stopped',
          'unexpected status',
        }.contains(text) ||
        text.startsWith('unable to get last line from task log') ||
        _warnings.hasMatch(text);
  }

  /// A missing status represents a final verification failure (e.g. timeout).
  void recordStatus(
    PowerBatchSession source,
    Guest target,
    TaskIdentity task,
    ServerTaskStatus? status,
  ) {
    final row = _rows[target];
    if (source != session ||
        row == null ||
        row.stage != PowerBatchStage.running) {
      return;
    }
    if (task != row.task || status == null) {
      row.uncertainTask();
      return;
    }
    final exit = status.exitStatus;
    if (status.status == 'running' && exit == null) return;
    if (!status.isDone ||
        exit == null ||
        exit.trim() != exit ||
        exit.isEmpty ||
        _ambiguousExit(exit)) {
      row.uncertainTask();
      return;
    }
    row.outcome = status.succeeded
        ? OperationOutcome.succeeded
        : OperationOutcome.failed;
    row.stage = PowerBatchStage.awaitingInventory;
  }

  /// Projects the existing terminal result only after the fixture journal
  /// has committed the exact row's reconciliation. A failed journal write
  /// withholds settlement but does not discard the observed task outcome.
  void recordJournalReconciliation(
    PowerBatchSession source,
    Guest target, {
    required bool committed,
  }) {
    final row = _rows[target];
    if (source != session ||
        row == null ||
        row.stage != PowerBatchStage.awaitingInventory) {
      return;
    }
    row.stage = committed
        ? switch (row.outcome) {
            OperationOutcome.succeeded => PowerBatchStage.succeeded,
            OperationOutcome.failed => PowerBatchStage.failed,
            _ => PowerBatchStage.unknown,
          }
        : PowerBatchStage.unknown;
  }

  PowerInventoryRead? beginInventoryRead(PowerBatchSession source) {
    if (source != session || _read != null) return null;
    final ready = [
      for (final row in _rows.entries)
        if (row.value.stage == PowerBatchStage.awaitingInventory) row.key,
    ];
    if (ready.isEmpty) return null;
    return _read = PowerInventoryRead._(_clock(), ready);
  }

  /// Supply only a clean, authenticated inventory response, or null on failure.
  void finishInventoryRead(
    PowerBatchSession source,
    PowerInventoryRead read,
    Inventory? inventory,
  ) {
    if (source != session || !identical(read, _read)) return;
    _read = null;
    final now = _clock();
    final fresh =
        inventory != null &&
        inventory.malformedGuestRecords == 0 &&
        !inventory.fetchedAt.isBefore(read._startedAt) &&
        !inventory.fetchedAt.isAfter(now) &&
        now.difference(read._startedAt) < const Duration(minutes: 2);
    for (final guest in read._targets) {
      final row = _rows[guest]!;
      row.stage = PowerBatchStage.unknown;
      if (!fresh) continue;
      final peers = inventory.guests.where((g) => g.vmid == guest.vmid).take(2);
      final nodes = inventory.nodes
          .where((n) => n.name.trim() == guest.node)
          .take(2);
      if (peers.length != 1 ||
          nodes.length != 1 ||
          nodes.single.name != guest.node ||
          nodes.single.status != 'online') {
        continue;
      }
      final current = peers.single;
      if (current.node != guest.node ||
          current.kind != guest.kind ||
          current.name != guest.name ||
          current.isTemplate ||
          (!current.isRunning && !current.isStopped)) {
        continue;
      }
      if (row.outcome == OperationOutcome.failed) {
        row.stage = PowerBatchStage.failed;
      } else if (switch (action) {
        GuestAction.start || GuestAction.reboot => current.isRunning,
        GuestAction.shutdown || GuestAction.stop => current.isStopped,
      }) {
        row.stage = PowerBatchStage.succeeded;
      }
    }
  }
}
