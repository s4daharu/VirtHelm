import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/guest_power_timeline.dart';

final at = DateTime.utc(2026, 12, 19, 12);
const vm = Guest(
  node: 'alpha',
  kind: 'qemu',
  vmid: 101,
  name: 'example',
  status: 'running',
);
const ct = Guest(
  node: 'alpha',
  kind: 'lxc',
  vmid: 101,
  name: 'example',
  status: 'stopped',
);
const node = Node(name: 'alpha', status: 'online');

RecentServerTask worker(
  int pid,
  String operation, {
  String? wireOp,
  String wireId = '101',
  String? id = '101',
  String reportedNode = 'alpha',
  String wireNode = 'alpha',
  bool disputedStart = false,
  bool future = false,
  String status = 'stopped',
  String? outcome = 'OK',
  String actor = 'audit@pve',
  String wireActor = 'audit@pve',
}) {
  final start = at.subtract(Duration(seconds: pid + 1));
  return RecentServerTask(
    upid:
        'UPID:$wireNode:${pid.toRadixString(16).padLeft(8, "0")}:00000001:${(start.millisecondsSinceEpoch ~/ 1000).toRadixString(16)}:${wireOp ?? operation}:$wireId:$wireActor:',
    node: reportedNode,
    operation: operation,
    resourceId: id,
    actor: actor,
    status: status,
    exitStatus: outcome,
    startedAt: disputedStart ? at : start,
    endedAt: future ? at.add(const Duration(seconds: 1)) : start,
  );
}

GuestPowerTimeline? review(
  List<RecentServerTask> rows, {
  Guest target = vm,
  List<Guest>? guests,
  List<Node> nodes = const [node],
  int bad = 0,
  bool consistent = true,
  int omitted = 0,
  int malformed = 0,
  int denied = 0,
}) => GuestPowerTimeline.fromHistory(
  guest: target,
  inventory: Inventory(
    nodes: nodes,
    guests: guests ?? [target],
    fetchedAt: at,
    malformedGuestRecords: bad,
    haLocationIdentitiesConsistent: consistent,
  ),
  history: ReadCollection(
    values: rows,
    omittedRecords: omitted,
    malformedRecords: malformed,
    permissionDeniedNodes: denied,
  ),
  observedAt: at,
);
void main() {
  test(
    'reports only allowlisted completed power workers for the exact guest kind, newest first',
    () {
      for (final (target, prefix) in [(vm, 'qm'), (ct, 'vz')]) {
        final other = prefix == 'qm' ? 'vz' : 'qm';
        final r = review([
          worker(4, '${prefix}stop', outcome: 'private error'),
          worker(1, '${prefix}start'),
          worker(3, '${prefix}reboot', outcome: null),
          worker(2, '${prefix}shutdown'),
          worker(5, '${other}start'),
          worker(6, 'hastart'),
          worker(7, 'vzdump'),
          worker(8, 'qmclone'),
          worker(9, 'qmmigrate'),
          worker(10, '${prefix}stop', status: 'running'),
        ], target: target)!;
        expect(r.workers.map((v) => v.result.name), [
          'ok',
          'ok',
          'unknown',
          'nonOk',
        ]);
        expect(
          r.workers.map((v) => v.startedAt),
          List.generate(4, (i) => at.subtract(Duration(seconds: i + 2))),
        );
      }
    },
  );
  test(
    'requires canonical decimal IDs separately in both sources and exact worker metadata',
    () {
      final rows = [
        worker(1, 'qmstart', wireId: '0101'),
        worker(2, 'qmstart', id: '101 '),
        worker(3, 'qmstart', id: null),
        worker(4, 'qmstart', id: '102'),
        worker(5, 'qmstart', wireOp: 'vzstart'),
        worker(6, 'qmstart', reportedNode: 'beta'),
        worker(7, 'qmstart', wireNode: 'beta'),
        worker(8, 'qmstart', disputedStart: true),
        worker(9, 'qmstart', future: true),
        worker(10, 'qmstart', actor: 'other@pve'),
      ];
      expect(review(rows)!.workers, isEmpty);
    },
  );
  test('power log sentinels and warnings do not confirm a failed worker', () {
    for (final raw in [
      'unexpected status',
      'Unable to get last line from task log: secret',
      'WARNINGS: 2',
      'Warnings : 0',
    ]) {
      expect(
        review([
          worker(1, 'qmstart', outcome: raw),
        ])!.workers.single.result.name,
        'unknown',
      );
    }
  });
  test(
    'wire-level normalization is not result corroboration; older result display unchanged',
    () {
      final seed = worker(1, 'qmstart');
      for (final (status, exit) in [
        ('ok', null),
        ('OK ', null),
        ('stopped', ' OK'),
        ('OK', 'ok'),
        ('ok', 'OK'),
        ('stopped', 'WARNINGS: 1'),
        ('stopped', 'unexpected status'),
        ('stopped', 'unable to get last line from task log: private'),
        ('OK', 'contradiction'),
      ]) {
        final row = RecentServerTask.fromApi({
          'type': 'qmstart',
          'upid': seed.upid,
          'id': '101',
          'user': seed.actor,
          'status': status,
          'exitstatus': ?exit,
          'starttime': seed.startedAt!.millisecondsSinceEpoch ~/ 1000,
          'endtime': seed.endedAt!.millisecondsSinceEpoch ~/ 1000,
        }, node: 'alpha');
        expect(
          review([row])!.workers.single.result.name,
          'unknown',
          reason: '$status / $exit',
        );
        if (status == 'ok' && exit == null) expect(row.exitStatus, 'OK');
      }
    },
  );
  test('counts all process claims including rows otherwise excluded', () {
    expect(
      review([
        worker(1, 'qmstart'),
        worker(1, 'vzdump', wireId: '202', reportedNode: 'beta'),
      ])!.workers,
      isEmpty,
    );
  });
  test(
    'rejects partial, ambiguous, stale-object, placeholder and oversized inventory or task inputs',
    () {
      expect(review([], guests: [vm, ct]), isNull);
      expect(review([], target: vm, guests: [ct]), isNull);
      expect(
        review(
          [],
          nodes: [
            node,
            const Node(name: ' ALPHA ', status: 'online'),
          ],
        ),
        isNull,
      );
      expect(review([], nodes: []), isNull);
      expect(review([], bad: 1), isNull);
      expect(review([], consistent: false), isNull);
      expect(
        review(List.generate(61, (i) => worker(i + 1, 'qmstart'))),
        isNull,
      );
    },
  );
  test(
    'omitted or malformed records cannot vouch for unique process claims',
    () {
      final history = [worker(1, 'qmstart')];
      expect(review(history, omitted: 1)!.workers, isEmpty);
      expect(review(history, malformed: 1)!.unscannable, isTrue);
      expect(review(history, denied: 1)!.workers, hasLength(1));
    },
  );
  test(
    'wire IDs must be exact integers or exact decimal strings, legacy display unchanged',
    () {
      final seed = worker(1, 'qmstart');
      RecentServerTask parsed(Object id) => RecentServerTask.fromApi({
        'type': 'qmstart',
        'upid': seed.upid,
        'id': id,
        'user': seed.actor,
        'status': 'OK',
        'starttime': seed.startedAt!.millisecondsSinceEpoch ~/ 1000,
        'endtime': seed.endedAt!.millisecondsSinceEpoch ~/ 1000,
      }, node: 'alpha');
      for (final id in [101, '101']) {
        expect(review([parsed(id)])!.workers, hasLength(1));
      }
      expect(parsed(101.0).resourceId, '101');
      for (final id in [101.0, '0101', '+101', ' 101']) {
        expect(review([parsed(id)])!.workers, isEmpty);
      }
    },
  );
  test(
    'discloses bounded coverage and never turns absent rows into a guest-state finding',
    () {
      final r = review([], denied: 1)!;
      expect(r.limited, isTrue);
      expect(r.workers, isEmpty);
    },
  );
}
