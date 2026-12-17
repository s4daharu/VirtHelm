import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_task_followup.dart';
import 'package:virthelm/core/models.dart';

DateTime _at(int minute) => DateTime.utc(2026, 12, 17, 12, minute);
String _hex(int value) => value.toRadixString(16).padLeft(8, '0');
const _nodes = [
  Node(name: 'pve-a', status: 'online'),
  Node(name: 'pve-b', status: 'online'),
];

RecentServerTask _worker(
  int identity, {
  String node = 'pve-a',
  String? vmid = '101',
  String? upidVmid,
  String operation = 'vzdump',
  String encodedOperation = 'vzdump',
  String state = 'stopped',
  String? exit = 'ERROR: synthetic detail must not be exposed',
  int? start = 1,
  int? end = 2,
  int? upidStart,
  String? pid,
  String pstart = '00000002',
}) => RecentServerTask(
  node: node,
  upid:
      'UPID:$node:${pid ?? _hex(identity)}:$pstart:${_hex(_at(upidStart ?? start ?? 0).millisecondsSinceEpoch ~/ 1000)}:$encodedOperation:${upidVmid ?? vmid ?? ''}:fixture@pve!private:',
  operation: operation,
  resourceId: vmid,
  status: state,
  exitStatus: exit,
  startedAt: start == null ? null : _at(start),
  endedAt: end == null ? null : _at(end),
);

BackupTaskFollowupReport _report(
  List<RecentServerTask> rows, {
  List<Node> nodes = _nodes,
  DateTime? observedAt,
  int denied = 0,
  int failed = 0,
  int omitted = 0,
}) => BackupTaskFollowupReport.fromHistory(
  history: ReadCollection(
    values: rows,
    permissionDeniedNodes: denied,
    failedNodes: failed,
    omittedRecords: omitted,
  ),
  observedNodes: nodes,
  observedAt: observedAt ?? _at(20),
);

void main() {
  test('a falsely late row cannot override the earlier start in its UPID', () {
    final report = _report([
      _worker(1, end: 3),
      _worker(2, exit: 'OK', start: 4, upidStart: 2, end: 5),
    ]);
    expect(report.groups.single.followup, BackupWorkerFollowup.orderUncertain);
    expect(report.groups.single.laterOk, isNull);
  });

  test('uses only the reviewed UPID hex widths for dating a backup worker', () {
    final report = _report([
      _worker(1, end: 3, pstart: '100000002'),
      _worker(2, exit: 'OK', start: 4, end: 5, pid: '04'),
      _worker(3, exit: 'OK', start: 4, end: 5, pstart: '04'),
    ]);
    expect(report.withheldRows, 2);
    expect(report.workerCount, 1);
    expect(report.groups.single.mostRecentKnownNonOkAt, _at(3));
    expect(report.groups.single.laterOk, isNull);
  });

  test(
    'later OK requires an exact VMID on the same node and nonoverlapping times',
    () {
      final first = _worker(1, end: 3);
      final later = _worker(2, exit: 'OK', start: 4, end: 5);
      final report = _report([
        _worker(3, node: 'pve-b', exit: 'OK', start: 10, end: 11),
        _worker(4, vmid: '102', exit: 'OK', start: 10, end: 11),
        later,
        first,
      ]);
      final group = report.groups.single;
      expect(group.node, 'pve-a');
      expect(group.vmid, 101);
      expect(group.mostRecentKnownNonOkAt, _at(3));
      expect(group.latestNonOk?.reference.upid, first.upid);
      expect(group.followup, BackupWorkerFollowup.laterOkObserved);
      expect(group.laterOk?.endedAt, _at(5));
      expect(group.toString(), isNot(contains('synthetic detail')));
    },
  );

  test(
    'a later OK on another node or VMID does not satisfy this follow-up',
    () {
      final report = _report([
        _worker(1),
        _worker(2, node: 'pve-b', exit: 'OK', start: 4, end: 5),
        _worker(3, vmid: '102', exit: 'OK', start: 4, end: 5),
        _worker(4, exit: 'OK', start: 0, end: 1),
      ]);
      expect(
        report.groups.single.followup,
        BackupWorkerFollowup.noLaterOkObserved,
      );
      expect(report.groups.single.laterOk, isNull);
    },
  );

  test('choose the latest dated non-OK, not an older failure before an OK', () {
    final report = _report([
      _worker(1),
      _worker(2, exit: 'OK', start: 3, end: 4),
      _worker(3, start: 5, end: 6),
    ]);
    expect(report.groups.single.mostRecentKnownNonOkAt, _at(6));
    expect(
      report.groups.single.followup,
      BackupWorkerFollowup.noLaterOkObserved,
    );
  });

  test(
    'adjacent equal or overlapping timestamps cannot prove later success',
    () {
      for (final start in [2, 3]) {
        final report = _report([
          _worker(1, end: 3),
          _worker(2, exit: 'OK', start: start, end: 4),
        ]);
        expect(
          report.groups.single.followup,
          BackupWorkerFollowup.orderUncertain,
        );
        expect(report.groups.single.laterOk, isNull);
      }
    },
  );

  test(
    'missing, reversed, future, and clock-invalid timestamps remain uncertain',
    () {
      for (final task in [
        _worker(2, exit: 'OK', start: null, end: 5),
        _worker(2, exit: 'OK', start: 4, end: null),
        _worker(2, exit: 'OK', start: 5, end: 4),
        _worker(2, exit: 'OK', start: 19, end: 21),
      ]) {
        final report = _report([_worker(1), task]);
        expect(
          report.groups.single.followup,
          BackupWorkerFollowup.orderUncertain,
        );
        expect(report.groups.single.laterOk, isNull);
      }
      final wrongClock = _report([
        _worker(1),
        _worker(2, exit: 'OK', start: 4, end: 5),
      ], observedAt: _at(0));
      expect(wrongClock.groups.single.mostRecentKnownNonOkAt, isNull);
      expect(
        wrongClock.groups.single.followup,
        BackupWorkerFollowup.orderUncertain,
      );
    },
  );

  test('a tied or undated competing non-OK prevents later OK attribution', () {
    for (final competing in [_worker(2), _worker(2, end: null)]) {
      final report = _report([
        _worker(1),
        competing,
        _worker(3, exit: 'OK', start: 4, end: 5),
      ]);
      expect(report.groups.single.mostRecentKnownNonOkAt, _at(2));
      expect(
        report.groups.single.followup,
        BackupWorkerFollowup.orderUncertain,
      );
      expect(report.groups.single.laterOk, isNull);
    }
    expect(_report([_worker(1), _worker(2)]).groups.single.latestNonOk, isNull);
  });

  test('unattributed backup workers do not lend a VMID or later outcome', () {
    final report = _report([
      _worker(1),
      _worker(2, vmid: null),
      _worker(3, vmid: '0101', exit: 'OK', start: 4, end: 5),
      _worker(4, vmid: '999', upidVmid: '101', exit: 'OK', start: 4, end: 5),
      _worker(5, vmid: '101 ', upidVmid: '101', exit: 'OK', start: 4, end: 5),
    ]);
    expect(
      report.groups.single.followup,
      BackupWorkerFollowup.noLaterOkObserved,
    );
    expect(report.unattributed, hasLength(4));
    expect(report.unattributed.every((task) => task.vmid == null), isTrue);
  });

  test(
    'hidden or duplicate node and task identities do not supply follow-up',
    () {
      final report = _report(
        [
          _worker(1, node: 'pve-a'),
          _worker(2, node: 'pve-c'),
          _worker(3, node: 'pve-b'),
          _worker(
            3,
            node: 'pve-b',
            operation: 'qmstop',
          ), // disputes the same UPID
          _worker(4, node: 'pve-b', encodedOperation: 'qmstop'),
          _worker(5, node: 'pve-b', operation: 'VZDUMP'),
        ],
        nodes: [
          ..._nodes,
          const Node(name: 'pve-a ', status: 'offline'),
        ],
      );
      expect(report.groups, isEmpty);
      expect(report.unattributed, isEmpty);
      expect(report.withheldRows, 6);
    },
  );

  test(
    'running and ambiguous text do not become successful or failed workers',
    () {
      final report = _report([
        _worker(1, state: 'running', exit: 'OK', end: null),
        _worker(2, exit: 'unknown'),
        _worker(3, exit: 'OK\n'),
        _worker(4, exit: null),
      ]);
      expect(report.groups, isEmpty);
      expect(report.workerCount, 4);
      expect(report.unresolvedWorkerCount, 4);
    },
  );

  test(
    'ACL and cap caveats stay distinct from positive visible relationships',
    () {
      final report = _report(
        [_worker(1), _worker(2, exit: 'OK', start: 3, end: 4)],
        denied: 2,
        failed: 1,
        omitted: 19,
      );
      expect(report.permissionDeniedNodes, 2);
      expect(report.failedNodes, 1);
      expect(report.omittedRecords, 19);
      expect(report.isPartial, isTrue);
      expect(report.scanLimited, isFalse);
      expect(
        report.groups.single.followup,
        BackupWorkerFollowup.laterOkObserved,
      );

      final oversized = _report([for (var i = 0; i < 61; i++) _worker(i)]);
      expect(oversized.scanLimited, isTrue);
      expect(oversized.groups, isEmpty);
      expect(oversized.unattributed, isEmpty);
    },
  );
}
