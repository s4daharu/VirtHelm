import 'models.dart';
import 'task_temporal_context.dart';

/// Reported worker results, not a guest-level timeline or an outcome rate.
final class RepeatedWorkerResult {
  const RepeatedWorkerResult._(
    this.node,
    this.operationLabel,
    this.completions,
  );

  final String node;
  final String operationLabel;
  final List<DateTime> completions;
}

typedef _WorkerProcess = ({String node, int pid, int processStart});

final _hex = RegExp(r'^[0-9a-fA-F]+$');

/// Only sanitized fields from an already accepted, bounded task observation.
final class TaskWorkerRepeatReport {
  const TaskWorkerRepeatReport._({
    required this.observedAt,
    required this.groups,
    required this.nonOkRows,
    required this.excludedRows,
    required this.withheldRows,
    required this.permissionDeniedNodes,
    required this.failedNodes,
    required this.malformedRecords,
    required this.omittedRecords,
    required this.scanLimited,
  });

  final DateTime observedAt;
  final List<RepeatedWorkerResult> groups;
  final int nonOkRows;
  final int excludedRows;
  final int withheldRows;
  final int permissionDeniedNodes;
  final int failedNodes;
  final int malformedRecords;
  final int omittedRecords;
  final bool scanLimited;

  /// Even without known omissions, PVE history is not an exhaustive history.
  bool get isPartial =>
      scanLimited ||
      withheldRows > 0 ||
      permissionDeniedNodes > 0 ||
      failedNodes > 0 ||
      malformedRecords > 0 ||
      omittedRecords > 0;

  factory TaskWorkerRepeatReport.fromHistory({
    required ReadCollection<RecentServerTask> history,
    required List<Node> observedNodes,
    required DateTime observedAt,
  }) {
    final buckets = <(String, String), (String, List<DateTime>)>{};
    var nonOk = 0;
    var excluded = 0;
    var withheld = 0;
    // Same bounded accepted rows as the existing worker-time comparison.
    final limited = history.values.length > 60 || observedNodes.length > 256;
    if (!limited) {
      final rosterClaims = <String, int>{};
      final exactNodes = <String>{};
      for (final node in observedNodes) {
        rosterClaims.update(node.name.trim(), (n) => n + 1, ifAbsent: () => 1);
        if (Node.isExactTargetName(node.name)) exactNodes.add(node.name);
      }
      final claims = <_WorkerProcess, int>{};
      final inputs = [
        for (final row in history.values) (row, _processClaim(row.upid)),
      ];
      for (final (_, claim) in inputs) {
        if (claim != null) {
          claims.update(claim, (n) => n + 1, ifAbsent: () => 1);
        }
      }
      for (final (row, claim) in inputs) {
        if (claim == null ||
            claim.node != row.node ||
            !exactNodes.contains(row.node) ||
            rosterClaims[row.node] != 1 ||
            claims[claim] != 1) {
          withheld++;
          continue;
        }
        if (!row.isDone) {
          excluded++;
          continue;
        }
        final observed = observedWorkerTimes(
          row,
          observedAt,
          allowSameSecond: true,
        );
        if (observed == null) {
          withheld++;
          continue;
        }
        if (observed.result != TemporalWorkerResult.nonOk) {
          excluded++;
          continue;
        }
        nonOk++;
        final (_, completions) = buckets.putIfAbsent((
          row.node,
          row.operation,
        ), () => (observed.operationLabel, <DateTime>[]));
        completions.add(observed.endedAt);
      }
    }
    final findings =
        [
          for (final MapEntry(key: (node, operation), value: (label, times))
              in buckets.entries)
            if (times.length >= 2)
              (
                operation,
                RepeatedWorkerResult._(
                  node,
                  label,
                  List.unmodifiable(times..sort()),
                ),
              ),
        ]..sort((a, b) {
          final recent = b.$2.completions.last.compareTo(a.$2.completions.last);
          if (recent != 0) return recent;
          final node = a.$2.node.compareTo(b.$2.node);
          return node != 0 ? node : a.$1.compareTo(b.$1);
        });
    return TaskWorkerRepeatReport._(
      observedAt: observedAt.toUtc(),
      groups: List.unmodifiable(findings.map((finding) => finding.$2)),
      nonOkRows: nonOk,
      excludedRows: excluded,
      withheldRows: withheld,
      permissionDeniedNodes: history.permissionDeniedNodes,
      failedNodes: history.failedNodes,
      malformedRecords: history.malformedRecords,
      omittedRecords: history.omittedRecords,
      scanLimited: limited,
    );
  }
}

/// The PID and process-start counter jointly identify a process on that node.
/// Count claims before validating individual rows so that conflicting claims,
/// including alternate hex spellings or a different resource, cannot inflate
/// a group's results. No process identifiers are copied to the report.
_WorkerProcess? _processClaim(String upid) {
  if (upid.length > 512) return null;
  final fields = upid.split(':');
  if (fields.length != 9 ||
      fields[0] != 'UPID' ||
      !Node.isExactTargetName(fields[1]) ||
      fields[2].length != 8 ||
      (fields[3].length != 8 && fields[3].length != 9) ||
      !_hex.hasMatch(fields[2]) ||
      !_hex.hasMatch(fields[3])) {
    return null;
  }
  final pid = int.parse(fields[2], radix: 16);
  final processStart = int.parse(fields[3], radix: 16);
  if (pid == 0 || processStart == 0) return null;
  return (node: fields[1], pid: pid, processStart: processStart);
}
