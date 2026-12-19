import 'models.dart';
import 'task_temporal_context.dart';

enum NodeIncidentMarker { inventoryObservation, foregroundRuleTrigger }

typedef NodeIncidentAnchor = ({
  String node,
  DateTime observedAt,
  NodeIncidentMarker marker,
});

/// An explicit, bounded time comparison, not an assertion of causation.
final class IncidentNodeTimeline {
  const IncidentNodeTimeline._({
    required this.anchor,
    required this.historyObservedAt,
    required this.workers,
    required this.historyLimited,
    required this.withheldRows,
  });

  static const radius = Duration(minutes: 15);

  final NodeIncidentAnchor anchor;
  final DateTime historyObservedAt;
  final List<ObservedWorkerTimes> workers;
  final bool historyLimited;
  final int withheldRows;

  DateTime get from => anchor.observedAt.subtract(radius);
  DateTime get to => anchor.observedAt.add(radius);

  /// A collision is withheld, never normalized into an accepted identity.
  /// This also gates samples used to establish a historical rule marker.
  static bool hasExactNode(String name, List<Node> roster) {
    if (!Node.isExactTargetName(name) || roster.length > 256) return false;
    final folded = name.toLowerCase();
    var found = false;
    for (final candidate in roster) {
      if (candidate.name.trim().toLowerCase() != folded) continue;
      if (found || candidate.name != name) return false;
      found = true;
    }
    return found;
  }

  static bool eligible({
    required NodeIncidentAnchor anchor,
    required List<Node> roster,
    required int rowCount,
    required DateTime historyObservedAt,
  }) {
    final marker = anchor.observedAt;
    return rowCount <= 60 &&
        marker.microsecondsSinceEpoch > 0 &&
        marker.toUtc().year < 9999 &&
        historyObservedAt.toUtc().year < 9999 &&
        !marker.isAfter(historyObservedAt) &&
        hasExactNode(anchor.node, roster);
  }

  /// Only validated worker times and typed outcome labels leave this builder.
  static IncidentNodeTimeline? fromHistory({
    required NodeIncidentAnchor anchor,
    required List<Node> roster,
    required ReadCollection<RecentServerTask> history,
    required DateTime historyObservedAt,
  }) {
    if (!eligible(
      anchor: anchor,
      roster: roster,
      rowCount: history.values.length,
      historyObservedAt: historyObservedAt,
    )) {
      return null;
    }
    final from = anchor.observedAt.subtract(radius);
    final to = anchor.observedAt.add(radius);
    final inputs = [
      for (final row in history.values) (row, workerProcessClaim(row.upid)),
    ];
    final claims = <WorkerProcessClaim, int>{};
    for (final (_, claim) in inputs) {
      if (claim != null && claim.node == anchor.node) {
        claims.update(claim, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final workers = <ObservedWorkerTimes>[];
    var withheld = 0;
    for (final (row, claim) in inputs) {
      if (row.node != anchor.node) continue;
      if (claim == null || claim.node != anchor.node || claims[claim] != 1) {
        withheld++;
        continue;
      }
      if (!row.isDone) continue;
      final worker = observedWorkerTimes(
        row,
        historyObservedAt,
        allowSameSecond: true,
      );
      if (worker == null) {
        withheld++;
      } else if (!worker.endedAt.isBefore(from) &&
          !worker.startedAt.isAfter(to)) {
        workers.add(worker);
      }
    }
    workers.sort((a, b) {
      final byTime = a.startedAt.compareTo(b.startedAt);
      if (byTime != 0) return byTime;
      final byEnd = a.endedAt.compareTo(b.endedAt);
      if (byEnd != 0) return byEnd;
      final byOperation = a.operationLabel.compareTo(b.operationLabel);
      return byOperation != 0
          ? byOperation
          : a.result.index.compareTo(b.result.index);
    });
    return IncidentNodeTimeline._(
      anchor: anchor,
      historyObservedAt: historyObservedAt.toUtc(),
      workers: List.unmodifiable(workers),
      historyLimited: !history.complete,
      withheldRows: withheld,
    );
  }
}
