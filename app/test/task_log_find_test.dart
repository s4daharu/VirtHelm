import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_log_find.dart';

void main() {
  TaskInspection inspection(List<TaskLogEntry> rows, {int malformed = 0}) =>
      TaskInspection(
        log: TaskLogResult(entries: rows, malformedRecords: malformed),
      );
  test(
    'only unambiguous, bounded printable original line text is searchable',
    () {
      final source = inspection([
        const TaskLogEntry(number: 101, text: 'retained'),
        const TaskLogEntry(number: 103, text: 'ambiguous'),
        const TaskLogEntry(number: 103, text: 'duplicate'),
        const TaskLogEntry(number: 105, text: 'fake\u202e label'),
        const TaskLogEntry(number: 106, text: 'unpaired\ud800'),
        TaskLogEntry.fromApi({'n': 108, 't': '${'x' * 499}🦊needle'}),
        const TaskLogEntry(number: 1010, text: 'not on this page'),
      ], malformed: 1);
      final page = TaskLogFindPage.fromInspection(source, 100)!;
      expect(page.partial, isTrue);
      expect(page.rows.map((e) => e.number), [101, 108]);
      expect(page.rows.last.text, 'x' * 499);
      expect(page.matching('…'), isEmpty);
      expect(page.matching('needle'), isEmpty);
      expect(page.matching('d' * 257), isEmpty);
      expect(page.matching('retained'), [0]);
      expect(page.matching(''), isEmpty);
    },
  );
  test('query is literal, case-sensitive, bounded; rows count once', () {
    final page = TaskLogFindPage.fromInspection(
      inspection([
        const TaskLogEntry(number: 1, text: '🇮🇳 e\u0301 .* .*'),
        const TaskLogEntry(number: 2, text: '.* APP'),
      ]),
      0,
    )!;
    expect(page.partial, isFalse);
    expect(page.matching('.*'), [0, 1]);
    expect(page.matching('🇮🇳'), [0]);
    expect(page.matching('é'), isEmpty);
    expect(page.matching('app'), isEmpty);
  });
  test('denied, impossible page, and excess list are not search sources', () {
    const log = TaskLogResult(
      entries: [TaskLogEntry(number: 1, text: 'private')],
      malformedRecords: 0,
    );
    expect(
      TaskLogFindPage.fromInspection(
        const TaskInspection(log: log, logError: 'denied'),
        0,
      ),
      isNull,
    );
    for (final start in [-1, 1, 500]) {
      expect(
        TaskLogFindPage.fromInspection(const TaskInspection(log: log), start),
        isNull,
      );
    }
    expect(
      TaskLogFindPage.fromInspection(
        inspection(List.filled(101, log.entries.first)),
        0,
      ),
      isNull,
    );
    expect(
      TaskLogFindPage.fromInspection(
        inspection(log.entries, malformed: 100),
        0,
      ),
      isNull,
    );
    final last = TaskLogFindPage.fromInspection(
      inspection([const TaskLogEntry(number: 500, text: 'final')]),
      400,
    )!;
    expect(last.atVisitLimit, isTrue);
    expect(last.partial, isTrue);
  });
}
