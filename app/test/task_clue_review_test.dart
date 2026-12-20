import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_clue_review.dart';
import 'package:virthelm/core/task_insights.dart';

void main() {
  const failed = ServerTaskStatus(
    status: 'stopped',
    exitStatus: 'non-OK fixture',
  );
  const marker = 'TASK ERROR: Permission denied';
  TaskInspection page(
    List<String> lines, {
    ServerTaskStatus? status = failed,
    int start = 0,
    int omitted = 0,
    String? statusError,
    String? logError,
  }) => TaskInspection(
    status: status,
    statusError: statusError,
    logError: logError,
    log: TaskLogResult(
      malformedRecords: omitted,
      entries: [
        for (var i = 0; i < lines.length; i++)
          TaskLogEntry(number: start + i + 1, text: lines[i]),
      ],
    ),
  );
  TaskClueReview? review(TaskInspection d, {int start = 0, bool ha = false}) =>
      TaskClueReview.fromInspection(d, pageStart: start, haRequest: ha);

  test(
    'clue review preserves exact current page positions and overlapping families',
    () {
      final data = page([
        marker,
        "ERROR: failed to acquire lock x: Permission denied",
        'INFO: Permission denied',
        'ERROR: Connection refused',
      ], start: 100);
      final r = review(data, start: 100)!;
      expect(r.byFamily[TaskLogClue.permission], [0, 1]);
      expect(r.byFamily[TaskLogClue.lock], [1]);
      expect(r.byFamily[TaskLogClue.connection], [3]);
      expect(r.page.rows[1].number, 102);
      expect(() => r.byFamily.clear(), throwsUnsupportedError);
      expect(
        () => r.byFamily[TaskLogClue.lock]!.add(2),
        throwsUnsupportedError,
      );
      data.log!.entries.clear();
      expect(r.page.rows.length, 4);
    },
  );
  test('clue review withholds when source, worker or page is uncertain', () {
    for (final d in [
      page([]),
      page(['no marker here']),
      page([marker], status: null),
      page([marker], status: const ServerTaskStatus(status: 'running')),
      page([
        marker,
      ], status: const ServerTaskStatus(status: 'stopped', exitStatus: 'OK')),
      page([marker], statusError: 'Denied'),
      page([marker], logError: 'Denied'),
      page([marker], omitted: 1),
      page([marker, 'x' * 501]),
      page([marker, 'unsafe\u2066']),
      page([marker, 'unsafe\u061c']),
      page([marker, 'hidden\u200bcontext']),
      page([marker, 'unpaired\ud800']),
      page([marker, 'line\nline']),
      page(List.filled(101, marker)),
      page([marker], start: 1),
    ]) {
      expect(review(d), isNull);
    }
    expect(review(page([marker]), ha: true), isNull);
    expect(review(page([marker]), start: 500), isNull);
    expect(review(page([marker]), start: 1), isNull);
  });
  test(
    'clue review rejects unsafe exits but does not use the Find query cap',
    () {
      TaskClueReview? withExit(String exit) => review(
        page([
          marker,
        ], status: ServerTaskStatus(status: 'stopped', exitStatus: exit)),
      );
      for (final exit in [
        '\u061c',
        '\u200e',
        '\u200f',
        '\ud800',
        '\udc00',
        'failed\u061c',
        'OK\u200b',
        'E\u00adRROR',
        '\ufeffok',
        'broken\ud800',
      ]) {
        expect(withExit(exit), isNull);
      }
      for (final count in [257, 500]) {
        expect(withExit('x' * count), isNotNull);
      }
      expect(withExit('x' * 501), isNull);
    },
  );
}
