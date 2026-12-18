import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_temporal_context.dart';

final _today = DateTime.utc(2026, 12, 18);

RecentServerTask _task(
  int pid,
  int? start,
  int? end, {
  String node = 'pve-a',
  String? encodedNode,
  String status = 'stopped',
  String? exit = 'OK',
  String operation = 'vzdump',
  String? encodedOperation,
  int? encodedStart,
}) => RecentServerTask(
  upid:
      'UPID:${encodedNode ?? node}:${pid.toRadixString(16).padLeft(8, '0')}'
      ':00000001:'
      '${(_today.millisecondsSinceEpoch ~/ 1000 + (encodedStart ?? start ?? 0)).toRadixString(16)}'
      ':${encodedOperation ?? operation}:100:private-user@pve!private-token:',
  node: node,
  operation: operation,
  status: status,
  startedAt: start == null ? null : _today.add(Duration(seconds: start)),
  endedAt: end == null ? null : _today.add(Duration(seconds: end)),
  exitStatus: exit,
);

TaskTemporalContext? _compare(
  RecentServerTask selection,
  List<RecentServerTask> rows, {
  bool partial = false,
}) => TaskTemporalContext.fromHistory(
  node: selection.node,
  upid: selection.upid,
  history: ReadCollection(values: rows, omittedRecords: partial ? 2 : 0),
  observedAt: _today.add(const Duration(seconds: 60)),
);

void main() {
  test(
    'only exact same-node completed workers with positive overlap appear',
    () {
      final anchor = _task(1, 10, 30);
      final match = _task(2, 5, 13, exit: 'ERROR: private path');
      final inside = _task(3, 14, 19);
      final ha = _task(4, 29, 43, operation: 'hamigrate');
      final result = _compare(anchor, [
        ha,
        _task(5, 8, 18, node: 'pve-b'),
        _task(6, 30, 50),
        _task(7, 4, 10),
        anchor,
        inside,
        match,
      ])!;
      expect(result.overlaps.map((row) => row.overlap.inSeconds), [3, 5, 1]);
      expect(result.overlaps.map((row) => row.result.name), [
        'nonOk',
        'ok',
        'haAccepted',
      ]);
      expect(result.comparableRows, 5);
      expect(result.unusableRows, 0);
      expect(result.partialHistory, isFalse);
      expect(result.selected.startedAt, anchor.startedAt);
    },
  );

  test('unknown and limited evidence is not evidence of no overlap', () {
    final anchor = _task(1, 10, 30);
    final duplicate = _task(3, 7, 14);
    final result = _compare(anchor, [
      anchor,
      _task(2, 7, 21, status: 'running'),
      duplicate,
      duplicate,
      _task(4, 31, 11),
      _task(5, 16, 16),
      _task(6, 16, null),
      _task(7, 15, 61),
      _task(8, 12, 18, encodedNode: 'pve-b'),
      _task(9, 12, 18, encodedStart: 11),
      _task(10, 12, 18, encodedOperation: 'hamigrate'),
      _task(11, 12, 18, operation: 'untrusted label'),
    ], partial: true)!;
    expect(result.overlaps, isEmpty);
    expect(result.comparableRows, 0);
    expect(result.unusableRows, 11);
    expect(result.partialHistory, isTrue);
  });

  test('a unique present anchor needs a confirmed positive interval', () {
    final anchor = _task(1, 1, 20);
    expect(_compare(anchor, [_task(2, 4, 12)]), isNull);
    expect(_compare(anchor, [anchor, anchor]), isNull);
    final unknownStart = _task(1, null, 20);
    expect(_compare(unknownStart, [unknownStart]), isNull);
    final pending = _task(1, 1, 20, status: 'running');
    expect(_compare(pending, [pending]), isNull);
    final equalTimes = _task(1, 15, 15);
    expect(_compare(equalTimes, [equalTimes]), isNull);
  });

  test('unknown worker outcome does not invent one from valid times', () {
    final anchor = _task(1, 10, 30, exit: null);
    final result = _compare(anchor, [
      anchor,
      _task(2, 20, 31, operation: 'hamigrate', exit: null),
    ])!;
    expect(result.selected.result.name, 'unknown');
    expect(result.overlaps.single.result.name, 'haUnconfirmed');
  });

  test('an oversized history cannot select evidence from a prefix', () {
    final anchor = _task(1, 10, 30);
    final oversized = [anchor, for (var i = 2; i <= 61; i++) _task(i, 5, 26)];
    expect(_compare(anchor, oversized), isNull);
  });
}
