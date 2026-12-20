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
  String? encodedPid,
  String encodedProcessStart = '00000001',
}) => RecentServerTask(
  upid:
      'UPID:${encodedNode ?? node}:${encodedPid ?? pid.toRadixString(16).padLeft(8, '0')}'
      ':$encodedProcessStart:'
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
  int malformed = 0,
  int denied = 0,
}) => TaskTemporalContext.fromHistory(
  node: selection.node,
  upid: selection.upid,
  history: ReadCollection(
    values: rows,
    omittedRecords: partial ? 2 : 0,
    malformedRecords: malformed,
    permissionDeniedNodes: denied,
  ),
  observedAt: _today.add(const Duration(seconds: 60)),
);

void main() {
  test(
    'duration peers match the exact node and operation, not overlap or result',
    () {
      final anchor = _task(1, 20, 30);
      final earlier = _task(2, 1, 6, exit: null);
      final equal = _task(3, 32, 32);
      final longer = _task(4, 40, 60);
      final report = _compare(anchor, [
        equal,
        _task(5, 30, 35, operation: 'qmstop'),
        _task(6, 32, 36, node: 'pve-b'),
        longer,
        anchor,
        earlier,
        _task(7, 34, 61),
        _task(8, 1, 7, encodedOperation: 'qmstop'),
        _task(9, 1, 2, status: 'running'),
      ], denied: 1)!.durations!;
      expect(report.selected.elapsedSeconds, 10);
      expect(report.peers.map((p) => p.elapsedSeconds), [20, 0, 5]);
      expect(report.peers.map(report.secondsDifference), [-10, 10, 5]);
      expect(report.withheldRows, 3);
      expect(report.partialHistory, isTrue);
      expect(() => report.peers.clear(), throwsUnsupportedError);
    },
  );

  test(
    'duration peers with ambiguous claims or indistinguishable intervals are withheld',
    () {
      final anchor = _task(0x0f, 20, 30);
      final valid = _task(0xFF, 40, 48);
      final duplicatePeer = _task(0x0a, 1, 6);
      final distinctPeer = _task(0x0c, 1, 12);
      final report = _compare(anchor, [
        anchor,
        valid,
        duplicatePeer,
        distinctPeer,
        _task(
          0x0a,
          70,
          71,
          encodedPid: '0000000A',
          encodedProcessStart: '000000001',
        ),
        _task(0x0d, 1, 12),
      ])!.durations!;
      expect(report.peers.map((p) => p.elapsedSeconds), [8]);
      expect(report.withheldRows, 4);
      expect(
        _compare(anchor, [
          anchor,
          valid,
          _task(0x0f, 1, 2, encodedPid: '0000000F'),
        ])!.durations,
        isNull,
      );
      expect(
        _compare(anchor, [
          anchor,
          valid,
          _task(0x99, 1, 2, node: 'PVE-A'),
        ])!.durations,
        isNull,
      );
      expect(
        _compare(anchor, [
          anchor,
          _task(2, 1, 2, operation: 'VZDUMP'),
        ])!.durations,
        isNull,
      );
    },
  );

  test(
    'discarded rows and raw encoded aliases withhold only duration evidence',
    () {
      final anchor = _task(1, 20, 30);
      final peer = _task(2, 20, 35);
      final rows = [anchor, peer];
      expect(_compare(anchor, rows)!.durations, isNotNull);
      for (final report in [
        _compare(anchor, rows, partial: true)!,
        _compare(anchor, rows, malformed: 1)!,
        _compare(anchor, [...rows, _task(3, 20, 35, encodedNode: 'PVE-A ')])!,
      ]) {
        expect(report.durations, isNull);
        expect(report.overlaps.single.overlap.inSeconds, 10);
      }
    },
  );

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
