import 'models.dart';

const taskInsightPageSize = 100;
const taskInsightLogLimit = 500;
const _maxLineLength = 500;

enum TaskWorkerObservation {
  unavailable,
  unknown,
  running,
  stoppedUnknown,
  stoppedOk,
  stoppedNonOk,
  haAccepted,
  haUnconfirmed,
}

enum TaskLogCoverage { unavailable, emptyPage, incompletePage, visiblePage }

enum TaskLogClue {
  noneRecognized,
  storageSpace,
  permission,
  connection,
  lock,
  multiple,
}

enum TaskNextCheck {
  lookUpStatus,
  waitForStatus,
  checkResult,
  reviewOperation,
  reviewStorage,
  reviewAccess,
  reviewConnection,
  reviewLocks,
  reviewHaPlacement,
}

/// A display-only summary of the task details already loaded for one current
/// session, node, UPID and log page. The caller must check that scope. The
/// result retains only enum values, never log lines, raw errors or identity.
final class TaskInsights {
  const TaskInsights._(this.worker, this.logCoverage, this.clue);

  factory TaskInsights.fromInspection(
    TaskInspection inspection, {
    required int pageStart,
    required bool haRequest,
  }) {
    final worker = observeTaskWorker(inspection, haRequest: haRequest);
    final log = inspection.logError == null ? inspection.log : null;
    final coverage = _coverage(log, pageStart);
    return TaskInsights._(
      worker,
      coverage,
      worker == TaskWorkerObservation.stoppedNonOk &&
              coverage == TaskLogCoverage.visiblePage
          ? _findClue(log!.entries)
          : null,
    );
  }

  final TaskWorkerObservation worker;
  final TaskLogCoverage logCoverage;

  /// Null means not evaluated; [TaskLogClue.noneRecognized] means the narrow
  /// checks did not recognize a clue in this page, not that no error occurred.
  final TaskLogClue? clue;

  TaskNextCheck get nextCheck => switch (worker) {
    TaskWorkerObservation.unavailable ||
    TaskWorkerObservation.unknown ||
    TaskWorkerObservation.stoppedUnknown => TaskNextCheck.lookUpStatus,
    TaskWorkerObservation.running => TaskNextCheck.waitForStatus,
    TaskWorkerObservation.stoppedOk => TaskNextCheck.checkResult,
    TaskWorkerObservation.haAccepted ||
    TaskWorkerObservation.haUnconfirmed => TaskNextCheck.reviewHaPlacement,
    TaskWorkerObservation.stoppedNonOk => switch (clue) {
      TaskLogClue.storageSpace => TaskNextCheck.reviewStorage,
      TaskLogClue.permission => TaskNextCheck.reviewAccess,
      TaskLogClue.connection => TaskNextCheck.reviewConnection,
      TaskLogClue.lock => TaskNextCheck.reviewLocks,
      null ||
      TaskLogClue.noneRecognized ||
      TaskLogClue.multiple => TaskNextCheck.reviewOperation,
    },
  };
}

final _ambiguousExit = {'unknown', 'running', 'stopped', 'ok'};
final _unsafeText = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]');

/// The single worker-status interpretation shared by the header and insights.
TaskWorkerObservation observeTaskWorker(
  TaskInspection inspection, {
  required bool haRequest,
}) {
  final status = inspection.statusError == null ? inspection.status : null;
  if (status == null) return TaskWorkerObservation.unavailable;
  if (status.status == 'running') return TaskWorkerObservation.running;
  if (!status.isDone) return TaskWorkerObservation.unknown;
  final exit = usableTaskExit(inspection);
  if (exit == 'OK') {
    return haRequest
        ? TaskWorkerObservation.haAccepted
        : TaskWorkerObservation.stoppedOk;
  }
  if (haRequest) return TaskWorkerObservation.haUnconfirmed;
  return exit == null
      ? TaskWorkerObservation.stoppedUnknown
      : TaskWorkerObservation.stoppedNonOk;
}

/// Validates the existing display-only exit value. Nonterminal, missing or
/// ambiguous results must not be echoed in the task header.
String? usableTaskExit(TaskInspection inspection) {
  final status = inspection.status;
  if (inspection.statusError != null || status == null || !status.isDone) {
    return null;
  }
  final exit = status.exitStatus;
  if (exit == 'OK') return exit;
  return exit == null ||
          exit.isEmpty ||
          exit.length > _maxLineLength ||
          exit.trim() != exit ||
          _unsafeText.hasMatch(exit) ||
          _ambiguousExit.contains(exit.toLowerCase())
      ? null
      : exit;
}

TaskLogCoverage _coverage(TaskLogResult? log, int start) {
  if (log == null) return TaskLogCoverage.unavailable;
  if (start < 0 ||
      start >= taskInsightLogLimit ||
      start % taskInsightPageSize != 0 ||
      log.malformedRecords != 0 ||
      log.entries.length > taskInsightPageSize) {
    return TaskLogCoverage.incompletePage;
  }
  if (log.entries.isEmpty) return TaskLogCoverage.emptyPage;
  for (var i = 0; i < log.entries.length; i++) {
    final line = log.entries[i];
    // An incomplete/invalid/out-of-order page is not used to classify clues.
    // The gateway's 500-character cap appends an ellipsis when it truncates.
    if (line.number != start + i + 1 ||
        line.text.length > _maxLineLength ||
        _unsafeText.hasMatch(line.text)) {
      return TaskLogCoverage.incompletePage;
    }
  }
  return TaskLogCoverage.visiblePage;
}

final _error = RegExp(r'^(?:TASK )?ERROR: +');
final _space = RegExp(r'(?:^|: | - )no space left on device\.?$');
final _permission = RegExp(r'(?:^|: | - )permission denied\.?$');
final _connection = RegExp(
  r'(?:^|: | - )(?:connection timed out|connection refused|no route to host)\.?$',
);
final _lock = RegExp(
  r"(?:^|: | - )(?:unable to acquire lock|can't lock file|failed to acquire lock)(?: |$)",
);

/// Closed evidence families for one literal displayed error line. Callers must
/// establish worker outcome and page coverage before interpreting any match.
/// One line can match more than one family; that does not select a cause.
Iterable<TaskLogClue> recognizedTaskLogClues(String text) sync* {
  final prefix = _error.firstMatch(text);
  if (prefix == null) return;
  final message = text.substring(prefix.end).trimRight().toLowerCase();
  for (final (pattern, clue) in [
    (_space, TaskLogClue.storageSpace),
    (_permission, TaskLogClue.permission),
    (_connection, TaskLogClue.connection),
    (_lock, TaskLogClue.lock),
  ]) {
    if (pattern.hasMatch(message)) yield clue;
  }
}

TaskLogClue _findClue(List<TaskLogEntry> entries) {
  var found = TaskLogClue.noneRecognized;
  for (final entry in entries) {
    for (final clue in recognizedTaskLogClues(entry.text)) {
      if (found != TaskLogClue.noneRecognized && found != clue) {
        return TaskLogClue.multiple;
      }
      found = clue;
    }
  }
  return found;
}
