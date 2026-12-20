import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_current_guest.dart';

final _now = DateTime.utc(2026, 12, 20, 12);
final _start = _now.subtract(const Duration(minutes: 10));
const _node = Node(name: 'alpha', status: 'online');
const _guest = Guest(
  node: 'alpha',
  kind: 'qemu',
  vmid: 101,
  name: 'Current candidate',
  status: 'running',
);
const _ct = Guest(
  node: 'alpha',
  kind: 'lxc',
  vmid: 101,
  name: 'Current container',
  status: 'stopped',
);
const _other = Guest(
  node: 'alpha',
  kind: 'qemu',
  vmid: 102,
  name: 'Unrelated',
  status: 'stopped',
);

RecentServerTask _worker({
  String op = 'qmstop',
  String? wireOp,
  String id = '101',
  String? wireId,
  String actor = 'fixture@pve',
  String? wireActor,
  String node = 'alpha',
  String? wireNode,
  String pid = '0000000a',
  String boot = '00000001',
  String status = 'stopped',
  bool exact = true,
  DateTime? start,
  DateTime? end,
}) => RecentServerTask(
  upid:
      'UPID:${wireNode ?? node}:$pid:$boot:${(_start.millisecondsSinceEpoch ~/ 1000).toRadixString(16)}:${wireOp ?? op}:${wireId ?? id}:${wireActor ?? actor}:',
  node: node,
  operation: op,
  resourceId: id,
  directPowerIdExact: exact,
  actor: actor,
  status: status,
  startedAt: start ?? _start,
  endedAt: end ?? _start,
  exitStatus: 'unrelated raw exit',
);

TaskCurrentGuest? _match(
  RecentServerTask selected, {
  List<RecentServerTask>? rows,
  List<Guest> guests = const [_guest],
  List<Node> nodes = const [_node],
  int missing = 0,
  int malformed = 0,
  int guestMalformed = 0,
  bool consistent = true,
  DateTime? at,
}) => TaskCurrentGuest.fromHistory(
  node: 'alpha',
  upid: selected.upid,
  history: ReadCollection(
    values: rows ?? [selected],
    omittedRecords: missing,
    malformedRecords: malformed,
  ),
  inventory: Inventory(
    nodes: nodes,
    guests: guests,
    fetchedAt: _now,
    malformedGuestRecords: guestMalformed,
    haLocationIdentitiesConsistent: consistent,
  ),
  observedAt: at ?? _now.add(const Duration(seconds: 1)),
);

void main() {
  test(
    'a distinct typed direct worker and exact current inventory provide independently dated observations',
    () {
      final match = _match(_worker(), guests: [_guest, _other])!;
      expect(match.guest, same(_guest));
      expect(match.workerStartedAt, _start);
      expect(match.workerEndedAt, _start);
      expect(match.historyObservedAt, _now.add(const Duration(seconds: 1)));
      expect(match.inventoryObservedAt, _now);
      for (final op in ['qmstart', 'qmstop', 'qmshutdown', 'qmreboot']) {
        expect(_match(_worker(op: op))?.guest, same(_guest));
      }
      for (final op in ['vzstart', 'vzstop', 'vzshutdown', 'vzreboot']) {
        expect(_match(_worker(op: op), guests: [_ct])?.guest, same(_ct));
      }
    },
  );
  test(
    'untyped, contradictory, incomplete worker identity does not open a candidate',
    () {
      for (final selected in [
        _worker(op: 'vzdump'),
        _worker(op: 'hamigrate'),
        _worker(op: 'qmmigrate'),
        _worker(op: 'vzstop'),
        _worker(exact: false),
        _worker(id: '0101'),
        _worker(wireId: '0101'),
        _worker(id: '102'),
        _worker(wireActor: 'other@pve'),
        _worker(wireOp: 'qmstart'),
        _worker(actor: ''),
        _worker(wireNode: 'alpha '),
        _worker(status: 'running'),
        _worker(start: _start.add(const Duration(seconds: 1))),
        _worker(end: _now.add(const Duration(seconds: 2))),
      ]) {
        expect(_match(selected), isNull, reason: selected.operation);
      }
    },
  );
  test(
    'duplicate canonical process or inventory candidates and hidden rows withhold matching',
    () {
      final row = _worker();
      for (final match in [
        _match(
          row,
          rows: [
            row,
            _worker(pid: '0000000A', boot: '000000001', id: '102'),
          ],
        ),
        _match(
          row,
          rows: [
            row,
            _worker(node: 'other', wireNode: 'ALPHA ', pid: '00000002'),
          ],
        ),
        _match(row, missing: 1),
        _match(row, malformed: 1),
        _match(row, guestMalformed: 1),
        _match(row, consistent: false),
        _match(row, guests: [_guest, _ct]),
        _match(
          row,
          nodes: [
            _node,
            const Node(name: 'Alpha', status: 'online'),
          ],
        ),
        _match(row, at: _now.subtract(const Duration(seconds: 1))),
        _match(
          row,
          guests: [
            const Guest(
              node: 'other',
              kind: 'qemu',
              vmid: 101,
              name: 'Different node',
              status: 'running',
            ),
          ],
        ),
        _match(
          row,
          guests: [
            const Guest(
              node: 'alpha',
              kind: 'qemu',
              vmid: 101,
              name: 'Template',
              status: 'stopped',
              isTemplate: true,
            ),
          ],
        ),
      ]) {
        expect(match, isNull);
      }
    },
  );
}
