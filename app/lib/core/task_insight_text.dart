import 'task_insights.dart';

/// Display and clipboard copy derived only from closed observation enums.
/// This formatter never receives task IDs, raw logs, exits, or error strings.
extension TaskInsightText on TaskInsights {
  String get workerLabel => switch (worker) {
    TaskWorkerObservation.unavailable => 'Unavailable.',
    TaskWorkerObservation.unknown => 'Unrecognized.',
    TaskWorkerObservation.running => 'Server reported it running.',
    TaskWorkerObservation.stoppedUnknown =>
      'Worker stopped; the result is unknown.',
    TaskWorkerObservation.stoppedOk => 'Worker stopped with an OK result.',
    TaskWorkerObservation.stoppedNonOk =>
      'Worker stopped with a non-OK result.',
    TaskWorkerObservation.haAccepted =>
      'HA request accepted; placement is not confirmed.',
    TaskWorkerObservation.haUnconfirmed =>
      'HA worker stopped; request acceptance is not confirmed.',
  };
  String get logCoverageLabel => switch (logCoverage) {
    TaskLogCoverage.unavailable => 'Page unavailable.',
    TaskLogCoverage.emptyPage => 'No lines returned for this page.',
    TaskLogCoverage.incompletePage => 'This page is incomplete.',
    TaskLogCoverage.visiblePage => 'Current page only.',
  };
  String? get clueLabel => switch (clue) {
    TaskLogClue.storageSpace => 'Log clue: Storage space',
    TaskLogClue.permission => 'Log clue: Access or permissions',
    TaskLogClue.connection => 'Log clue: Connection failure',
    TaskLogClue.lock => 'Log clue: Lock contention',
    TaskLogClue.noneRecognized => 'No supported error clue in this page.',
    TaskLogClue.multiple => 'Several different error clues in this page.',
    null => null,
  };
  String get nextCheckLabel => switch (nextCheck) {
    TaskNextCheck.lookUpStatus =>
      'Look up this task in Proxmox and confirm its result before repeating the operation.',
    TaskNextCheck.waitForStatus =>
      'Check this task again before repeating the operation.',
    TaskNextCheck.checkResult => 'Check that the expected result is visible.',
    TaskNextCheck.reviewOperation =>
      'Review this task’s full history and check the resource state before repeating the operation.',
    TaskNextCheck.reviewStorage =>
      'Review available space and storage health for this operation.',
    TaskNextCheck.reviewAccess =>
      'Review the task actor’s access to the affected resource.',
    TaskNextCheck.reviewConnection =>
      'Review the connection between the systems involved in the operation.',
    TaskNextCheck.reviewLocks =>
      'Check for another operation on the resource or a lock shown in Proxmox.',
    TaskNextCheck.reviewHaPlacement =>
      'Check HA resource status and the guest’s placement in Proxmox.',
  };

  String get handoffText => [
    'VirtHelm task handoff (v1)',
    'Task status: $workerLabel',
    'Log evidence: $logCoverageLabel',
    ?clueLabel,
    'Suggested next check: $nextCheckLabel',
    'A log clue does not establish the cause. Resource state was not independently verified.',
  ].join('\n');
}
