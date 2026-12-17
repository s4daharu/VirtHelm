import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_insights.dart';

const _nonOk = ServerTaskStatus(
  status: 'stopped',
  exitStatus: 'fixture failure',
);
const _ok = ServerTaskStatus(status: 'stopped', exitStatus: 'OK');

TaskInsights _insights({
  ServerTaskStatus? status = _nonOk,
  List<TaskLogEntry>? entries = const [],
  int omitted = 0,
  int start = 0,
  bool ha = false,
  String? statusError,
  String? logError,
}) => TaskInsights.fromInspection(
  TaskInspection(
    status: status,
    statusError: statusError,
    log: entries == null
        ? null
        : TaskLogResult(entries: entries, malformedRecords: omitted),
    logError: logError,
  ),
  pageStart: start,
  haRequest: ha,
);

TaskLogEntry _line(String text, [int n = 1]) =>
    TaskLogEntry(number: n, text: text);

void main() {
  test(
    'matches narrow error markers without inheriting arbitrary worker text',
    () {
      final cases = {
        'ERROR: Backup failed: No space left on device':
            TaskLogClue.storageSpace,
        'TASK ERROR: Permission denied': TaskLogClue.permission,
        'ERROR: transfer failed - Connection timed out': TaskLogClue.connection,
        "TASK ERROR: can't lock file example": TaskLogClue.lock,
      };
      for (final (message, kind) in cases.entries.map(
        (entry) => (entry.key, entry.value),
      )) {
        final result = _insights(entries: [_line(message)]);
        expect(result.worker, TaskWorkerObservation.stoppedNonOk);
        expect(result.logCoverage, TaskLogCoverage.visiblePage);
        expect(result.clue, kind);
        expect(result.nextCheck, switch (kind) {
          TaskLogClue.storageSpace => TaskNextCheck.reviewStorage,
          TaskLogClue.permission => TaskNextCheck.reviewAccess,
          TaskLogClue.connection => TaskNextCheck.reviewConnection,
          TaskLogClue.lock => TaskNextCheck.reviewLocks,
          _ => fail('Expected a recognized clue'),
        });
      }
    },
  );

  test('ordinary text and unaligned markers never become error clues', () {
    final observed = _insights(
      entries: [
        _line('INFO: an example failure: no space left on device'),
        _line('guest printed TASK ERROR: Permission denied', 2),
        _line('ERROR: Connection timed out while reading documentation', 3),
        _line('ERROR: permission denied sentinel-prose', 4),
        _line('TASK ERROR: known unknown case', 5),
        _line('  ERROR: Permission denied', 6),
        _line('error: Permission denied', 7),
      ],
    );
    expect(observed.logCoverage, TaskLogCoverage.visiblePage);
    expect(observed.clue, TaskLogClue.noneRecognized);
    expect(observed.nextCheck, TaskNextCheck.reviewOperation);
  });

  test(
    'multiple distinct clues stay ambiguous, duplicates of one type do not',
    () {
      final storage = _line('ERROR: No space left on device');
      final repeated = _line(
        'TASK ERROR: write failed: no space left on device.',
        2,
      );
      final access = _line('TASK ERROR: Permission denied', 3);
      expect(
        _insights(entries: [storage, repeated]).clue,
        TaskLogClue.storageSpace,
      );
      expect(
        _insights(entries: [storage, repeated, access]).clue,
        TaskLogClue.multiple,
      );
    },
  );

  test(
    'read failure, empty and unusable or partial page are separate from status',
    () {
      final storage = _line('ERROR: No space left on device');
      final unavailable = _insights(
        entries: [storage],
        logError: 'wrong-text-is-ignored',
      );
      expect(unavailable.logCoverage, TaskLogCoverage.unavailable);
      expect(unavailable.worker, TaskWorkerObservation.stoppedNonOk);
      expect(unavailable.clue, isNull);
      expect(_insights().logCoverage, TaskLogCoverage.emptyPage);
      expect(_insights(entries: null).logCoverage, TaskLogCoverage.unavailable);
      for (final partial in [
        _insights(entries: [storage], omitted: 1),
        _insights(entries: [storage, _line('gap', 3)]),
        _insights(entries: [_line('ERROR: No space left on device', 2)]),
        _insights(entries: [storage, storage]),
        _insights(entries: [storage], start: 100),
        _insights(
          entries: [_line('ERROR: No space left on device', 101)],
          start: 101,
        ),
        _insights(entries: [_line('line\nTASK ERROR: Permission denied')]),
        _insights(entries: [_line('x' * 501)]),
        _insights(entries: [for (var i = 1; i <= 101; i++) _line('line', i)]),
      ]) {
        expect(partial.logCoverage, TaskLogCoverage.incompletePage);
        expect(partial.clue, isNull);
      }
      expect(
        _insights(
          entries: [_line('ERROR: No space left on device', 101)],
          start: 100,
        ).clue,
        TaskLogClue.storageSpace,
      );
    },
  );

  test(
    'unavailable, running, unknown, and OK workers do not use log clues',
    () {
      final marker = [_line('TASK ERROR: Permission denied')];
      for (final (status, expected) in [
        (null, TaskWorkerObservation.unavailable),
        (
          const ServerTaskStatus(status: 'running'),
          TaskWorkerObservation.running,
        ),
        (
          const ServerTaskStatus(status: 'paused', exitStatus: 'fixture'),
          TaskWorkerObservation.unknown,
        ),
        (
          const ServerTaskStatus(status: 'stopped', exitStatus: 'unknown'),
          TaskWorkerObservation.stoppedUnknown,
        ),
        (
          const ServerTaskStatus(status: 'stopped', exitStatus: '\n'),
          TaskWorkerObservation.stoppedUnknown,
        ),
        (
          const ServerTaskStatus(status: 'stopped', exitStatus: 'ok'),
          TaskWorkerObservation.stoppedUnknown,
        ),
        (_ok, TaskWorkerObservation.stoppedOk),
      ]) {
        final result = _insights(status: status, entries: marker);
        expect(result.worker, expected);
        expect(result.logCoverage, TaskLogCoverage.visiblePage);
        expect(result.clue, isNull);
      }
      expect(
        _insights(
          status: _nonOk,
          statusError: 'fixture',
          entries: marker,
        ).worker,
        TaskWorkerObservation.unavailable,
      );
    },
  );

  test(
    'HA worker result is only request acceptance evidence, no log interpretation',
    () {
      final marker = [_line('TASK ERROR: Permission denied')];
      final accepted = _insights(status: _ok, entries: marker, ha: true);
      expect(accepted.worker, TaskWorkerObservation.haAccepted);
      expect(accepted.clue, isNull);
      expect(accepted.nextCheck, TaskNextCheck.reviewHaPlacement);
      final unconfirmed = _insights(entries: marker, ha: true);
      expect(unconfirmed.worker, TaskWorkerObservation.haUnconfirmed);
      expect(unconfirmed.clue, isNull);
    },
  );
}
