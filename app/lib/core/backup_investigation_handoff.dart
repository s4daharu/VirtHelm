import 'backup_task_followup.dart';
import 'task_insights.dart';

/// Optional result of a separately accepted check for the selected worker.
/// The worker and coverage are the exact accepted enum values. A null clue
/// means no classification may be included, even for a readable first page.
/// No identity, status string, error, or log line crosses this boundary.
typedef BackupInvestigationLogEvidence = ({
  DateTime observedAt,
  TaskWorkerObservation worker,
  TaskLogCoverage coverage,
  TaskLogClue? clue,
});

/// Formats one currently admitted failed-backup investigation, not a task list
/// row. The caller owns the case and must recheck it (and the same-worker,
/// same-page receipt, if used) on preview and on copy. Times cannot establish
/// identity or freshness. Pass null for a log page that has not been reviewed.
///
/// Dates are UTC. A null return withholds contradictory or out-of-range input;
/// it is not an empty report and should not overwrite the clipboard.
String? buildBackupInvestigationHandoff({
  required DateTime preparedAt,
  required DateTime inventoryObservedAt,
  required DateTime historyObservedAt,
  required DateTime workerStartedAt,
  required DateTime workerEndedAt,
  required BackupWorkerOutcome workerOutcome,
  required int deniedNodes,
  required int unavailableNodes,
  BackupInvestigationLogEvidence? logPage,
}) {
  // At most 256 inventory nodes; at least the selected worker's node yielded
  // evidence. Check each bound independently before adding the counts.
  const maxNodes = 256;
  if (workerOutcome != BackupWorkerOutcome.reportedNonOk ||
      deniedNodes < 0 ||
      deniedNodes >= maxNodes ||
      unavailableNodes < 0 ||
      unavailableNodes >= maxNodes ||
      deniedNodes + unavailableNodes >= maxNodes) {
    return null;
  }

  if (![
        preparedAt,
        inventoryObservedAt,
        historyObservedAt,
        workerStartedAt,
        workerEndedAt,
        ?logPage?.observedAt,
      ].every(_usableUtc) ||
      workerStartedAt.microsecondsSinceEpoch % Duration.microsecondsPerSecond !=
          0 ||
      workerEndedAt.microsecondsSinceEpoch % Duration.microsecondsPerSecond !=
          0 ||
      inventoryObservedAt.isAfter(historyObservedAt) ||
      workerStartedAt.isAfter(workerEndedAt) ||
      workerEndedAt.isAfter(historyObservedAt) ||
      historyObservedAt.isAfter(preparedAt)) {
    return null;
  }

  if (logPage != null &&
      (logPage.observedAt.isBefore(historyObservedAt) ||
          logPage.observedAt.isAfter(preparedAt) ||
          !_acceptedWorker(logPage.worker) ||
          (logPage.clue != null &&
              (logPage.worker != TaskWorkerObservation.stoppedNonOk ||
                  logPage.coverage != TaskLogCoverage.visiblePage)))) {
    return null;
  }

  return [
    'Backup investigation handoff',
    'Prepared: ${preparedAt.toIso8601String()}',
    'Inventory observed: ${inventoryObservedAt.toIso8601String()}',
    'Task history observed: ${historyObservedAt.toIso8601String()}',
    'Selected backup worker: reported stopped with a non-OK result.',
    'Reported start: ${workerStartedAt.toIso8601String()}',
    'Reported end: ${workerEndedAt.toIso8601String()}',
    'History scope: limited to the loaded task window. '
        'Denied node reads: $deniedNodes; unavailable node reads: $unavailableNodes.',
    if (logPage == null)
      'Task log: no confirmed inspection evidence.'
    else ...[
      'Task detail check: ${logPage.observedAt.toIso8601String()}',
      _workerLabel(logPage.worker),
      switch (logPage.coverage) {
        TaskLogCoverage.visiblePage =>
          'First log page: numbered entries returned. This does not establish complete log coverage.',
        TaskLogCoverage.emptyPage =>
          'First log page: no lines returned; no clue assessed.',
        TaskLogCoverage.incompletePage =>
          'First log page: incomplete; no clue assessed.',
        TaskLogCoverage.unavailable =>
          'First log page: unavailable; no clue assessed.',
      },
      if (logPage.coverage == TaskLogCoverage.visiblePage)
        if (logPage.clue case final clue?)
          'Clue on this page only: ${_clueLabel(clue)}.'
        else
          'No log clue included.',
    ],
    'Not checked here: archive association, guest backup outcome, or recoverability.',
    'A worker result or log clue does not establish cause.',
  ].join('\n');
}

bool _usableUtc(DateTime t) =>
    t.isUtc && t.microsecondsSinceEpoch > 0 && t.year <= 9999;

bool _acceptedWorker(TaskWorkerObservation worker) => switch (worker) {
  TaskWorkerObservation.running ||
  TaskWorkerObservation.stoppedOk ||
  TaskWorkerObservation.stoppedNonOk => true,
  _ => false,
};

String _workerLabel(TaskWorkerObservation worker) => switch (worker) {
  TaskWorkerObservation.running => 'Later task check: worker reported running.',
  TaskWorkerObservation.stoppedOk =>
    'Later task check: worker reported stopped with an OK result. This does not resolve the earlier non-OK result.',
  TaskWorkerObservation.stoppedNonOk =>
    'Later task check: worker reported stopped with a non-OK result.',
  _ => throw StateError('Unconfirmed worker observation'),
};

String _clueLabel(TaskLogClue clue) => switch (clue) {
  TaskLogClue.noneRecognized => 'none recognized',
  TaskLogClue.storageSpace => 'storage space',
  TaskLogClue.permission => 'access or permissions',
  TaskLogClue.connection => 'connection',
  TaskLogClue.lock => 'lock contention',
  TaskLogClue.multiple => 'multiple categories',
};
