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

  static String utcLabel(DateTime date) {
    final instant = date.toUtc().toIso8601String().replaceFirst('T', ' ');
    final suffix = instant.endsWith('.000Z') ? 5 : 1;
    return '${instant.substring(0, instant.length - suffix)} UTC';
  }

  /// A clipboard-safe brief built from typed observations only. In particular
  /// neither the node nor free-form operation labels are allowed into it.
  String get handoffText {
    final counts = {for (final kind in TemporalWorkerResult.values) kind: 0};
    for (final worker in workers) {
      counts[worker.result] = counts[worker.result]! + 1;
    }
    final marker = switch (anchor.marker) {
      NodeIncidentMarker.inventoryObservation =>
        'Node state observed in inventory',
      NodeIncidentMarker.foregroundRuleTrigger =>
        'Foreground node CPU rule triggered',
    };
    final nonOk = counts[TemporalWorkerResult.nonOk]!;
    final accepted = counts[TemporalWorkerResult.haAccepted]!;
    final unconfirmed = counts[TemporalWorkerResult.haUnconfirmed]!;
    return [
      'Node incident handoff',
      '$marker: ${utcLabel(anchor.observedAt)}',
      'Requested window: ${utcLabel(from)} to ${utcLabel(to)}',
      'History read: ${utcLabel(historyObservedAt)}',
      if (to.isAfter(historyObservedAt))
        'The requested window extends beyond the history read. Later activity was not observed by this read.',
      '',
      if (workers.isEmpty)
        'No comparable completed intervals in the loaded window.'
      else ...[
        'Comparable completed worker intervals overlapping the window: ${workers.length}.',
        'OK: ${counts[TemporalWorkerResult.ok]}; non-OK: $nonOk; unknown: ${counts[TemporalWorkerResult.unknown]}.',
        'HA requests accepted: $accepted; unconfirmed: $unconfirmed. Placement not verified.',
      ],
      'This bounded history does not show all activity.',
      if (historyLimited) 'Coverage limits were reported.',
      if (withheldRows > 0)
        'Same-node rows withheld across the loaded history: $withheldRows.',
      'The marker is not an outage start. Timing does not establish cause.',
      '',
      if (nonOk > 0)
        'Next check: review the non-OK worker details in Tasks and independently check resource state.'
      else if (accepted + unconfirmed > 0)
        'Next check: review HA status separately before making a placement decision.'
      else
        'Next check: review the node state independently before drawing a conclusion.',
    ].join('\n');
  }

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
