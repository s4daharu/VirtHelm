import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_investigation_handoff.dart';
import 'package:virthelm/core/backup_task_followup.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_insights.dart';

final _start = DateTime.utc(2026, 3, 7, 10);
final _end = _start.add(const Duration(seconds: 30));
final _inventory = _start.subtract(const Duration(seconds: 20));
final _history = _end.add(const Duration(seconds: 20));
final _page = _history.add(const Duration(seconds: 1));
final _prepared = _page.add(const Duration(seconds: 9));

BackupInvestigationLogEvidence _log({
  DateTime? at,
  TaskWorkerObservation worker = TaskWorkerObservation.stoppedNonOk,
  TaskLogCoverage coverage = TaskLogCoverage.visiblePage,
  TaskLogClue? clue = TaskLogClue.storageSpace,
}) => (observedAt: at ?? _page, worker: worker, coverage: coverage, clue: clue);

String? _report({
  DateTime? start,
  DateTime? end,
  DateTime? inventory,
  DateTime? history,
  DateTime? prepared,
  int denied = 0,
  int unavailable = 0,
  BackupWorkerOutcome worker = BackupWorkerOutcome.reportedNonOk,
  BackupInvestigationLogEvidence? log,
}) => buildBackupInvestigationHandoff(
  workerStartedAt: start ?? _start,
  workerEndedAt: end ?? _end,
  inventoryObservedAt: inventory ?? _inventory,
  historyObservedAt: history ?? _history,
  preparedAt: prepared ?? _prepared,
  deniedNodes: denied,
  unavailableNodes: unavailable,
  workerOutcome: worker,
  logPage: log,
);

void main() {
  test('history alone reports exactly one worker; no inferred checks', () {
    expect(_report(), '''
Backup investigation handoff
Prepared: 2026-03-07T10:01:00.000Z
Inventory observed: 2026-03-07T09:59:40.000Z
Task history observed: 2026-03-07T10:00:50.000Z
Selected backup worker: reported stopped with a non-OK result.
Reported start: 2026-03-07T10:00:00.000Z
Reported end: 2026-03-07T10:00:30.000Z
History scope: limited to the loaded task window. Denied node reads: 0; unavailable node reads: 0.
Task log: no confirmed inspection evidence.
Not checked here: archive association, guest backup outcome, or recoverability.
A worker result or log clue does not establish cause.''');
  });

  test('preserves separate reads and valid same-second boundaries', () {
    final report = _report(
      start: _end,
      inventory: _history,
      history: _history,
      prepared: _history,
      denied: 250,
      unavailable: 5,
      log: _log(at: _history),
    );
    expect(
      report,
      contains('Denied node reads: 250; unavailable node reads: 5.'),
    );
    expect(report, contains('Task detail check: 2026-03-07T10:00:50.000Z'));
    expect(report, contains('Clue on this page only: storage space.'));
  });

  test('closed clue vocabulary, qualified to a page, never a diagnosis', () {
    const labels = {
      TaskLogClue.storageSpace: 'storage space',
      TaskLogClue.permission: 'access or permissions',
      TaskLogClue.connection: 'connection',
      TaskLogClue.lock: 'lock contention',
      TaskLogClue.multiple: 'multiple categories',
      TaskLogClue.noneRecognized: 'none recognized',
    };
    expect(labels.keys.toSet(), TaskLogClue.values.toSet());
    for (final e in labels.entries) {
      final report = _report(log: _log(clue: e.key))!;
      expect(report, contains('Clue on this page only: ${e.value}.'));
      expect(
        report,
        contains('A worker result or log clue does not establish cause.'),
      );
    }
  });

  test(
    'unavailable, incomplete and empty pages never become a negative clue',
    () {
      const other = {
        TaskLogCoverage.incompletePage: 'incomplete',
        TaskLogCoverage.emptyPage: 'no lines returned',
        TaskLogCoverage.unavailable: 'unavailable',
      };
      for (final e in other.entries) {
        final report = _report(log: _log(coverage: e.key, clue: null))!;
        expect(
          report,
          contains('First log page: ${e.value}; no clue assessed.'),
        );
        expect(report, isNot(contains('none recognized')));
        for (final clue in TaskLogClue.values) {
          expect(
            _report(
              log: _log(coverage: e.key, clue: clue),
            ),
            isNull,
          );
        }
      }
      expect(_report(log: _log(clue: null)), contains('No log clue included.'));
    },
  );

  test('withholds output for ambiguous or inconsistent worker evidence', () {
    for (final v in BackupWorkerOutcome.values) {
      if (v != BackupWorkerOutcome.reportedNonOk) {
        expect(_report(worker: v), isNull);
        expect(_report(worker: v, log: _log()), isNull);
      }
    }
    for (final v in TaskWorkerObservation.values) {
      if (v == TaskWorkerObservation.stoppedNonOk) continue;
      expect(_report(log: _log(worker: v)), isNull);
      final later = switch (v) {
        TaskWorkerObservation.running => 'worker reported running.',
        TaskWorkerObservation.stoppedOk =>
          'worker reported stopped with an OK result. This does not resolve the earlier non-OK result.',
        _ => null,
      };
      final result = _report(log: _log(worker: v, clue: null));
      if (later == null) {
        expect(result, isNull);
      } else {
        expect(result, contains('Later task check: $later'));
        expect(result, contains('No log clue included.'));
        expect(
          result,
          contains(
            'Selected backup worker: reported stopped with a non-OK result.',
          ),
        );
      }
    }
  });

  test('rejects impossible node-read counts and combined overflow', () {
    for (final v in [-1, 256, 999999999999]) {
      expect(_report(denied: v), isNull);
      expect(_report(unavailable: v), isNull);
    }
    expect(_report(denied: 128, unavailable: 128), isNull);
    expect(_report(denied: 1, unavailable: 255), isNull);
  });

  test('refuses out-of-order and implausible times; UTC only', () {
    const tick = Duration(microseconds: 1);
    expect(_report(inventory: _history.add(tick)), isNull);
    expect(_report(start: _end.add(const Duration(seconds: 1))), isNull);
    expect(_report(end: _history.add(const Duration(seconds: 1))), isNull);
    expect(_report(prepared: _history.subtract(tick)), isNull);
    expect(_report(log: _log(at: _history.subtract(tick))), isNull);
    expect(_report(log: _log(at: _prepared.add(tick))), isNull);
    expect(_report(start: _start.add(tick)), isNull);
    expect(_report(end: _end.add(tick)), isNull);
    expect(_report(start: _start.toLocal()), isNull);
    expect(_report(end: _end.toLocal()), isNull);
    expect(_report(inventory: _inventory.toLocal()), isNull);
    expect(_report(history: _history.toLocal()), isNull);
    expect(_report(prepared: _prepared.toLocal()), isNull);
    expect(_report(log: _log(at: _page.toLocal())), isNull);
    expect(_report(start: DateTime.utc(1970)), isNull);
    expect(_report(inventory: DateTime.utc(1969)), isNull);
    expect(_report(prepared: DateTime.utc(10000)), isNull);
  });

  test('raw detail data never enters the handoff, even with a valid clue', () {
    const sensitive = 'private-node/UPID:example:vm-777:admin@example:';
    final insights = TaskInsights.fromInspection(
      TaskInspection(
        status: const ServerTaskStatus(
          status: 'stopped',
          exitStatus: sensitive,
        ),
        log: TaskLogResult(
          malformedRecords: 0,
          entries: const [
            TaskLogEntry(
              number: 1,
              text: 'ERROR: $sensitive - Permission denied',
            ),
          ],
        ),
      ),
      pageStart: 0,
      haRequest: false,
    );
    final report = _report(
      log: (
        observedAt: _page,
        worker: insights.worker,
        coverage: insights.logCoverage,
        clue: insights.clue,
      ),
    )!;
    expect(report, contains('Clue on this page only: access or permissions.'));
    for (final marker in [
      'private-node',
      'UPID',
      'vm-777',
      'admin@',
      'ERROR:',
    ]) {
      expect(report, isNot(contains(marker)));
    }
  });
}
