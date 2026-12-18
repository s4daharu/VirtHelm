import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_worker_repeats.dart';

final _time = DateTime.utc(2026, 12, 18, 10);
const _nodes = [
  Node(name: 'alpha', status: 'online'),
  Node(name: 'beta', status: 'offline'),
];

RecentServerTask _row(
  String pid,
  int end, {
  String node = 'alpha',
  String? wireNode,
  String operation = 'qmstart',
  String? wireOperation,
  String status = 'stopped',
  String? result = 'private worker error',
  String id = '100',
  bool missingStart = false,
  bool futureEnd = false,
  bool nonIntegralEnd = false,
  bool sameSecond = false,
}) {
  final finish = _time.add(Duration(seconds: end));
  final start = finish.subtract(Duration(seconds: sameSecond ? 0 : 1));
  return RecentServerTask(
    upid:
        'UPID:${wireNode ?? node}:$pid:00000001:'
        '${(start.millisecondsSinceEpoch ~/ 1000).toRadixString(16)}:'
        '${wireOperation ?? operation}:$id:private@pve!test:',
    node: node,
    operation: operation,
    actor: 'private@pve!test',
    exitStatus: result,
    status: status,
    resourceId: id,
    startedAt: missingStart ? null : start,
    endedAt: futureEnd
        ? _time.add(const Duration(seconds: 1))
        : nonIntegralEnd
        ? finish.add(const Duration(milliseconds: 1))
        : finish,
  );
}

TaskWorkerRepeatReport _review(
  List<RecentServerTask> rows, {
  List<Node> nodes = _nodes,
  int denied = 0,
  int failed = 0,
  int malformed = 0,
  int omitted = 0,
}) => TaskWorkerRepeatReport.fromHistory(
  history: ReadCollection(
    values: rows,
    permissionDeniedNodes: denied,
    failedNodes: failed,
    malformedRecords: malformed,
    omittedRecords: omitted,
  ),
  observedNodes: nodes,
  observedAt: _time,
);

void main() {
  test(
    'groups only repeats of the same node and operation, not the same guest',
    () {
      final report = _review([
        _row('00000001', -8, id: '100'),
        _row('00000002', 0, id: '200', sameSecond: true),
        _row('00000003', 0, id: '300'),
        _row('00000001', -10, node: 'beta'),
        _row('00000009', -9, operation: 'qmstop'),
        _row('00000004', -7, node: 'beta', operation: 'vzdump'),
        _row('00000005', -5, node: 'beta', operation: 'vzdump'),
      ]);
      expect(report.groups.map((g) => (g.node, g.operationLabel)), [
        ('alpha', 'Start VM'),
        ('beta', 'Backup guest'),
      ]);
      expect(report.groups.first.completions, [
        DateTime.utc(2026, 12, 18, 9, 59, 52),
        DateTime.utc(2026, 12, 18, 10),
        DateTime.utc(2026, 12, 18, 10),
      ]);
      expect(report.groups.last.completions, [
        DateTime.utc(2026, 12, 18, 9, 59, 53),
        DateTime.utc(2026, 12, 18, 9, 59, 55),
      ]);
      expect(report.nonOkRows, 7);
      expect(report.withheldRows, 0);
      expect(report.isPartial, isFalse);
    },
  );

  test(
    'duplicates, contradictory worker claims, and ambiguous nodes are not counted',
    () {
      final row = _row('00000004', -11);
      final report = _review(
        [
          row,
          row,
          _row('0000000a', -10),
          _row('0000000A', -9, operation: 'qmstop'),
          _row('00000006', -8, node: 'beta'),
          _row('00000007', -7, node: 'gamma'),
          _row('00000008', -6, wireOperation: 'qmstop'),
          _row('00000009', -5),
        ],
        nodes: [
          ..._nodes,
          const Node(name: 'beta ', status: 'unknown'),
        ],
      );
      expect(report.groups, isEmpty);
      expect(report.nonOkRows, 1);
      expect(report.withheldRows, 7);
      expect(report.isPartial, isTrue);
    },
  );

  test(
    'reports exclusions and each coverage limit without turning any into a repeat',
    () {
      final report = _review(
        [
          _row('00000001', -9, result: 'OK'),
          _row('00000002', -8, operation: 'hamigrate'),
          _row('00000003', -7, status: 'running'),
          _row('00000004', -6, result: 'unknown'),
          _row('00000005', -5, futureEnd: true),
          _row('00000006', -4, missingStart: true),
          _row('00000007', -3, nonIntegralEnd: true),
          _row('00000008', -2, result: 'escape\u202econtrol'),
        ],
        denied: 1,
        failed: 2,
        malformed: 3,
        omitted: 4,
      );
      expect(report.groups, isEmpty);
      expect(report.withheldRows, 3);
      expect(report.excludedRows, 5);
      expect(report.nonOkRows, 0);
      expect(report.permissionDeniedNodes, 1);
      expect(report.failedNodes, 2);
      expect(report.malformedRecords, 3);
      expect(report.omittedRecords, 4);
      expect(report.isPartial, isTrue);
    },
  );

  test('malformed metadata can dispute an otherwise valid process claim', () {
    final report = _review([
      _row('00000001', -9),
      _row('00000001', -8, wireOperation: ''),
      _row('00000002', -7),
    ]);
    expect(report.groups, isEmpty);
    expect(report.nonOkRows, 1);
    expect(report.withheldRows, 2);
  });

  test('an oversized observation never produces subset findings', () {
    final report = _review([
      for (var i = 1; i <= 61; i++)
        _row(i.toRadixString(16).padLeft(8, '0'), -i),
    ]);
    expect(report.groups, isEmpty);
    expect(report.nonOkRows, 0);
    expect(report.scanLimited, isTrue);
    expect(report.isPartial, isTrue);
  });
}
