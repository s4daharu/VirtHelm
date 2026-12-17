import 'models.dart';
import 'task_audit.dart';

enum BackupWorkerOutcome { reportedNonOk, reportedOk, running, unknown }

enum BackupWorkerFollowup { laterOkObserved, noLaterOkObserved, orderUncertain }

/// Exact already visible worker evidence, never a backup job, an archive
/// observation, or proof of a particular guest incarnation. The task reference
/// is for the existing scoped details route, never presentation or export.
final class ObservedBackupWorker {
  const ObservedBackupWorker._({
    required this.reference,
    required this.vmid,
    required this.outcome,
    required this.startedAt,
    required this.endedAt,
  });

  final TaskIdentity reference;
  String get node => reference.node;
  final int? vmid;
  final BackupWorkerOutcome outcome;
  final DateTime? startedAt;
  final DateTime? endedAt;
}

final class BackupWorkerFollowupGroup {
  const BackupWorkerFollowupGroup._({
    required this.node,
    required this.vmid,
    required this.nonOkCount,
    required this.mostRecentKnownNonOkAt,
    required this.latestNonOk,
    required this.laterOk,
    required this.followup,
  });

  final String node;
  final int vmid;
  final int nonOkCount;

  /// Latest among usable times only, never a complete server history.
  final DateTime? mostRecentKnownNonOkAt;

  /// A tie or wholly unknown timing cannot select one worker as latest.
  final ObservedBackupWorker? latestNonOk;
  final ObservedBackupWorker? laterOk;
  final BackupWorkerFollowup followup;
}

final _decimalVmid = RegExp(r'^[1-9][0-9]{2,8}$');
final _unsafeUpidField = RegExp(r'[\s/\x00-\x1f\x7f-\x9f]');
final _unsafeExit = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]');

final class BackupTaskFollowupReport {
  const BackupTaskFollowupReport._({
    required this.observedAt,
    required this.groups,
    required this.unattributed,
    required this.workerCount,
    required this.unresolvedWorkerCount,
    required this.permissionDeniedNodes,
    required this.failedNodes,
    required this.malformedRecords,
    required this.omittedRecords,
    required this.withheldRows,
    required this.scanLimited,
  });

  static const maxRows = 60;
  static const _maxObservedNodes = 256;
  final DateTime observedAt;
  final List<BackupWorkerFollowupGroup> groups;
  final List<ObservedBackupWorker> unattributed;
  final int workerCount;
  final int unresolvedWorkerCount;
  final int permissionDeniedNodes;
  final int failedNodes;
  final int malformedRecords;
  final int omittedRecords;
  final int withheldRows;
  final bool scanLimited;

  /// Even without reported omissions, PVE task results are a limited window.
  bool get isPartial =>
      scanLimited ||
      permissionDeniedNodes > 0 ||
      failedNodes > 0 ||
      malformedRecords > 0 ||
      omittedRecords > 0 ||
      withheldRows > 0;

  /// No HTTP, worker probing, log parsing, or chronology guesses. Candidates
  /// are evaluated only from the single already accepted server task window.
  factory BackupTaskFollowupReport.fromHistory({
    required ReadCollection<RecentServerTask> history,
    required List<Node> observedNodes,
    required DateTime observedAt,
  }) {
    var withheld = 0;
    var workerCount = 0;
    var unresolved = 0;
    final grouped = <(String, int), List<ObservedBackupWorker>>{};
    final unattributed = <ObservedBackupWorker>[];
    final limited =
        history.values.length > maxRows ||
        observedNodes.length > _maxObservedNodes;
    if (!limited) {
      final nodeClaims = <String, int>{};
      final exactNodes = <String>{};
      for (final node in observedNodes) {
        nodeClaims.update(
          node.name.trim(),
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        if (Node.isExactTargetName(node.name)) exactNodes.add(node.name);
      }
      final taskClaims = <TaskIdentity, int>{};
      for (final row in history.values) {
        final id = taskIdentity(row.node, row.upid);
        if (id != null) {
          taskClaims.update(id, (value) => value + 1, ifAbsent: () => 1);
        }
      }
      for (final row in history.values) {
        final id = taskIdentity(row.node, row.upid);
        final fields = id?.upid.split(':');
        if (row.operation != 'vzdump' && fields?[5] != 'vzdump') continue;
        if (id == null ||
            row.operation != 'vzdump' ||
            fields![5] != 'vzdump' ||
            fields[2].length != 8 ||
            (fields[3].length != 8 && fields[3].length != 9) ||
            fields[4].length != 8 ||
            _unsafeUpidField.hasMatch(fields[6]) ||
            _unsafeUpidField.hasMatch(fields[7]) ||
            taskClaims[id] != 1 ||
            nodeClaims[row.node] != 1 ||
            !exactNodes.contains(row.node)) {
          withheld++;
          continue;
        }
        final resource = row.resourceId;
        final vmid =
            resource != null &&
                fields[6] == resource &&
                _decimalVmid.hasMatch(resource)
            ? int.tryParse(resource)
            : null;
        final outcome = _workerOutcome(row);
        // The UPID encodes whole epoch seconds. Use that to corroborate the
        // separate row field, never to fill in absent or disputed row timing.
        final encodedStart = int.parse(fields[4], radix: 16);
        final rowStart = _dateInWindow(row.startedAt, observedAt);
        final start =
            encodedStart > 0 &&
                rowStart?.microsecondsSinceEpoch ==
                    encodedStart * Duration.microsecondsPerSecond
            ? rowStart
            : null;
        final end = _dateInWindow(row.endedAt, observedAt);
        final finish =
            row.isDone && start != null && end != null && !end.isBefore(start)
            ? end
            : null;
        final worker = ObservedBackupWorker._(
          reference: id,
          vmid: vmid,
          outcome: outcome,
          startedAt: start,
          endedAt: finish,
        );
        workerCount++;
        if (outcome == BackupWorkerOutcome.running ||
            outcome == BackupWorkerOutcome.unknown) {
          unresolved++;
        }
        if (vmid == null) {
          unattributed.add(worker);
        } else {
          (grouped[(row.node, vmid)] ??= []).add(worker);
        }
      }
    }

    final groups =
        [for (final entry in grouped.entries) ?_group(entry.key, entry.value)]
          ..sort((left, right) {
            final byEnd = _mostRecent(
              left.mostRecentKnownNonOkAt,
              right.mostRecentKnownNonOkAt,
            );
            if (byEnd != 0) return byEnd;
            final byNode = left.node.compareTo(right.node);
            return byNode != 0 ? byNode : left.vmid.compareTo(right.vmid);
          });
    unattributed.sort((left, right) {
      final time = _mostRecent(
        left.endedAt ?? left.startedAt,
        right.endedAt ?? right.startedAt,
      );
      return time == 0 ? left.node.compareTo(right.node) : time;
    });

    return BackupTaskFollowupReport._(
      observedAt: observedAt,
      groups: List.unmodifiable(groups),
      unattributed: List.unmodifiable(unattributed),
      workerCount: workerCount,
      unresolvedWorkerCount: unresolved,
      permissionDeniedNodes: history.permissionDeniedNodes,
      failedNodes: history.failedNodes,
      malformedRecords: history.malformedRecords,
      omittedRecords: history.omittedRecords,
      withheldRows: withheld,
      scanLimited: limited,
    );
  }
}

BackupWorkerOutcome _workerOutcome(RecentServerTask task) {
  if (task.status == 'running') return BackupWorkerOutcome.running;
  if (!task.isDone) return BackupWorkerOutcome.unknown;
  final result = task.exitStatus;
  if (result == 'OK') return BackupWorkerOutcome.reportedOk;
  if (result == null ||
      result.isEmpty ||
      result.length > 500 ||
      result.trim() != result ||
      _unsafeExit.hasMatch(result) ||
      const {
        'ok',
        'unknown',
        'running',
        'stopped',
      }.contains(result.toLowerCase())) {
    return BackupWorkerOutcome.unknown;
  }
  return BackupWorkerOutcome.reportedNonOk;
}

DateTime? _dateInWindow(DateTime? date, DateTime observedAt) =>
    date != null && date.millisecondsSinceEpoch > 0 && !date.isAfter(observedAt)
    ? date
    : null;

int _mostRecent(DateTime? left, DateTime? right) => left == null
    ? (right == null ? 0 : 1)
    : (right == null ? -1 : right.compareTo(left));

BackupWorkerFollowupGroup? _group(
  (String, int) key,
  List<ObservedBackupWorker> workers,
) {
  final nonOk =
      workers
          .where(
            (worker) => worker.outcome == BackupWorkerOutcome.reportedNonOk,
          )
          .toList()
        ..sort((left, right) => _mostRecent(left.endedAt, right.endedAt));
  if (nonOk.isEmpty) return null;
  final newestAt = nonOk.first.endedAt;
  final tied =
      newestAt != null &&
      nonOk
              .where(
                (worker) => worker.endedAt?.isAtSameMomentAs(newestAt) == true,
              )
              .length >
          1;
  final latest = newestAt != null && !tied ? nonOk.first : null;
  var uncertain =
      latest == null || nonOk.any((worker) => worker.endedAt == null);
  final later = <ObservedBackupWorker>[];
  if (!uncertain) {
    final finishedAt = latest.endedAt!;
    for (final worker in workers) {
      if (worker.outcome != BackupWorkerOutcome.reportedOk) continue;
      final start = worker.startedAt;
      final end = worker.endedAt;
      if (start == null || end == null) {
        uncertain = true;
      } else if (start.isAfter(finishedAt)) {
        later.add(worker);
      } else if (!end.isBefore(finishedAt)) {
        uncertain = true;
      }
    }
  }
  // A definitely later observation is positive evidence even if a different
  // success was ambiguous; an ambiguous competing failure above disallows it.
  later.sort((left, right) => _mostRecent(left.endedAt, right.endedAt));
  final followup = later.isNotEmpty
      ? BackupWorkerFollowup.laterOkObserved
      : uncertain
      ? BackupWorkerFollowup.orderUncertain
      : BackupWorkerFollowup.noLaterOkObserved;
  return BackupWorkerFollowupGroup._(
    node: key.$1,
    vmid: key.$2,
    nonOkCount: nonOk.length,
    mostRecentKnownNonOkAt: newestAt,
    latestNonOk: latest,
    laterOk: later.firstOrNull,
    followup: followup,
  );
}
