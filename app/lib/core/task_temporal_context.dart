import 'models.dart';
import 'task_audit.dart';

enum TemporalWorkerResult { ok, nonOk, unknown, haAccepted, haUnconfirmed }

typedef ObservedWorkerTimes = ({
  String operationLabel,
  DateTime startedAt,
  DateTime endedAt,
  TemporalWorkerResult result,
});

typedef ObservedWorkerOverlap = ({
  String operationLabel,
  DateTime startedAt,
  DateTime endedAt,
  TemporalWorkerResult result,
  Duration overlap,
});

typedef WorkerProcessClaim = ({String node, int pid, int processStart});

final _hex = RegExp(r'^[0-9a-fA-F]+$');

/// Identifies a claimed process, without accepting its other metadata. Count
/// claims before validating individual rows, including out-of-window rows,
/// so contradictory metadata or alternate hex spellings cannot add evidence.
WorkerProcessClaim? workerProcessClaim(String upid) {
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

final _operationCode = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,31}$');
final _unsafeEvidence = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]',
);

/// Local time comparison between one selected row and the recent rows already
/// observed on its node. It expresses neither causality nor full visibility.
final class TaskTemporalContext {
  const TaskTemporalContext._({
    required this.node,
    required this.observedAt,
    required this.selected,
    required this.overlaps,
    required this.comparableRows,
    required this.unusableRows,
    required this.partialHistory,
    required this.durations,
  });

  final String node;
  final DateTime observedAt;
  final ObservedWorkerTimes selected;
  final List<ObservedWorkerOverlap> overlaps;

  /// Other same-node rows, including both overlapping and disjoint intervals.
  final int comparableRows;
  final int unusableRows;
  final bool partialHistory;
  final TaskWorkerDurationComparison? durations;

  static TaskTemporalContext? fromHistory({
    required String node,
    required String upid,
    required ReadCollection<RecentServerTask> history,
    required DateTime observedAt,
    bool allowDurationComparison = true,
  }) {
    final selection = taskIdentity(node, upid);
    if (selection == null ||
        !Node.isExactTargetName(node) ||
        history.values.length > 60) {
      return null;
    }

    final claims = <TaskIdentity, int>{};
    for (final row in history.values) {
      final claim = taskIdentity(row.node, row.upid);
      if (claim != null) {
        claims.update(claim, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    if (claims[selection] != 1) return null;
    final anchor = history.values.singleWhere(
      (row) => row.node == node && row.upid == upid,
    );
    final selected = observedWorkerTimes(anchor, observedAt);
    if (selected == null) return null;

    final overlaps = <(String, ObservedWorkerOverlap)>[];
    var comparable = 0;
    var unusable = 0;
    for (final row in history.values) {
      if (row.node != node || identical(row, anchor)) continue;
      final claim = taskIdentity(row.node, row.upid);
      final peer = claims[claim] == 1
          ? observedWorkerTimes(row, observedAt)
          : null;
      if (peer == null) {
        unusable++;
        continue;
      }
      comparable++;
      final start = peer.startedAt.isAfter(selected.startedAt)
          ? peer.startedAt
          : selected.startedAt;
      final end = peer.endedAt.isBefore(selected.endedAt)
          ? peer.endedAt
          : selected.endedAt;
      if (end.isAfter(start)) {
        overlaps.add((
          row.upid,
          (
            operationLabel: peer.operationLabel,
            startedAt: peer.startedAt,
            endedAt: peer.endedAt,
            result: peer.result,
            overlap: end.difference(start),
          ),
        ));
      }
    }
    overlaps.sort((left, right) {
      final byStart = left.$2.startedAt.compareTo(right.$2.startedAt);
      return byStart != 0 ? byStart : left.$1.compareTo(right.$1);
    });
    return TaskTemporalContext._(
      node: node,
      observedAt: observedAt,
      selected: selected,
      overlaps: List.unmodifiable(overlaps.map((row) => row.$2)),
      comparableRows: comparable,
      unusableRows: unusable,
      partialHistory: !history.complete,
      durations: allowDurationComparison
          ? TaskWorkerDurationComparison._fromHistory(
              anchor,
              selected,
              history,
              observedAt,
            )
          : null,
    );
  }
}

/// Reported whole-second endpoints; this does not measure resource state,
/// job throughput, queue time, or resource-side duration.
typedef ReportedWorkerInterval = ({DateTime startedAt, DateTime endedAt});

extension ReportedWorkerElapsed on ReportedWorkerInterval {
  int get elapsedSeconds => endedAt.difference(startedAt).inSeconds;
}

final class TaskWorkerDurationComparison {
  const TaskWorkerDurationComparison._(
    this.selected,
    this.peers,
    this.withheldRows,
    this.partialHistory,
  );

  final ReportedWorkerInterval selected;
  final List<ReportedWorkerInterval> peers;
  final int withheldRows;
  final bool partialHistory;

  int secondsDifference(ReportedWorkerInterval peer) =>
      selected.elapsedSeconds - peer.elapsedSeconds;

  static TaskWorkerDurationComparison? _fromHistory(
    RecentServerTask anchor,
    ObservedWorkerTimes selected,
    ReadCollection<RecentServerTask> history,
    DateTime observedAt,
  ) {
    // Any discarded row could corroborate or dispute a retained canonical
    // process claim; the accepted subset cannot distinguish those cases.
    if (history.omittedRecords != 0 || history.malformedRecords != 0) {
      return null;
    }
    final node = anchor.node;
    final foldedNode = node.toLowerCase();
    bool aliases(String rawNode) =>
        rawNode != node && rawNode.trim().toLowerCase() == foldedNode;
    bool encodedAlias(String upid) {
      if (upid.length > 512 || !upid.startsWith('UPID:')) return false;
      final end = upid.indexOf(':', 5);
      return end > 5 && aliases(upid.substring(5, end));
    }

    final anchorClaim = workerProcessClaim(anchor.upid);
    if (anchorClaim == null || anchorClaim.node != node) return null;

    final inputs = [
      for (final row in history.values) (row, workerProcessClaim(row.upid)),
    ];
    final claims = <WorkerProcessClaim, int>{};
    for (final (row, claim) in inputs) {
      // The same visible name with different case/whitespace cannot establish
      // exact scope, whether it arrived as a row or only in its encoded UPID.
      if (aliases(row.node) || encodedAlias(row.upid)) return null;
      if (claim != null) {
        claims.update(claim, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    if (claims[anchorClaim] != 1) return null;

    final intervals = <ReportedWorkerInterval, int>{};
    var withheld = 0;
    for (final (row, claim) in inputs) {
      if (identical(row, anchor) ||
          row.node != node ||
          row.operation != anchor.operation) {
        continue;
      }
      final peer = claim != null && claim.node == node && claims[claim] == 1
          ? observedWorkerTimes(row, observedAt, allowSameSecond: true)
          : null;
      if (peer == null) {
        withheld++;
        continue;
      }
      final interval = (startedAt: peer.startedAt, endedAt: peer.endedAt);
      intervals.update(interval, (n) => n + 1, ifAbsent: () => 1);
    }

    final peers = <ReportedWorkerInterval>[];
    for (final MapEntry(key: interval, value: count) in intervals.entries) {
      // Equal displayed pairs have no other safe identity for selection.
      if (count == 1) {
        peers.add(interval);
      } else {
        withheld += count;
      }
    }
    if (peers.isEmpty) return null;
    peers.sort((left, right) {
      final end = right.endedAt.compareTo(left.endedAt);
      return end != 0 ? end : right.startedAt.compareTo(left.startedAt);
    });
    return TaskWorkerDurationComparison._(
      (startedAt: selected.startedAt, endedAt: selected.endedAt),
      List.unmodifiable(peers),
      withheld,
      !history.complete,
    );
  }
}

/// A sanitized completed worker interval corroborated by the encoded start.
/// Repeated-result review accepts zero-duration completions; overlap does not.
ObservedWorkerTimes? observedWorkerTimes(
  RecentServerTask row,
  DateTime observedAt, {
  bool allowSameSecond = false,
}) {
  final claim = taskIdentity(row.node, row.upid);
  final start = row.startedAt;
  final end = row.endedAt;
  if (claim == null ||
      !row.isDone ||
      start == null ||
      end == null ||
      (end.isBefore(start) ||
          (!allowSameSecond && start.isAtSameMomentAs(end))) ||
      end.isAfter(observedAt) ||
      end.microsecondsSinceEpoch % Duration.microsecondsPerSecond != 0 ||
      !_operationCode.hasMatch(row.operation)) {
    return null;
  }

  final fields = claim.upid.split(':');
  if (fields[5] != row.operation ||
      fields[2].length != 8 ||
      (fields[3].length != 8 && fields[3].length != 9) ||
      fields[4].length != 8 ||
      _unsafeEvidence.hasMatch(fields[6]) ||
      _unsafeEvidence.hasMatch(fields[7])) {
    return null;
  }
  // A reported whole-second start must agree with the identity. The UPID is
  // not a replacement for an absent or disputed timestamp.
  final encodedSeconds = int.parse(fields[4], radix: 16);
  if (encodedSeconds <= 0 ||
      encodedSeconds * Duration.microsecondsPerSecond !=
          start.microsecondsSinceEpoch) {
    return null;
  }
  return (
    operationLabel: row.operationLabel,
    startedAt: start.toUtc(),
    endedAt: end.toUtc(),
    result: _result(row),
  );
}

TemporalWorkerResult _result(RecentServerTask worker) {
  final exit = worker.exitStatus;
  if (worker.operation == 'hamigrate') {
    return exit == 'OK'
        ? TemporalWorkerResult.haAccepted
        : TemporalWorkerResult.haUnconfirmed;
  }
  if (exit == 'OK') return TemporalWorkerResult.ok;
  if (exit == null ||
      exit.isEmpty ||
      exit.length > 500 ||
      exit.trim() != exit ||
      _unsafeEvidence.hasMatch(exit) ||
      const {
        'ok',
        'unknown',
        'running',
        'stopped',
      }.contains(exit.toLowerCase())) {
    return TemporalWorkerResult.unknown;
  }
  return TemporalWorkerResult.nonOk;
}
