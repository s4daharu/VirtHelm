import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/storage_demand.dart';

void main() {
  final at = DateTime.utc(2026, 12, 18, 10, 15);
  const nodes = [
    Node(name: 'alpha', status: 'online'),
    Node(name: 'beta', status: 'online'),
  ];
  StoragePool pool({
    String node = 'alpha',
    String id = 'bulk',
    int? avail = 0,
    int? total = 100,
    int? used = 70,
    bool active = true,
    bool? enabled,
  }) => StoragePool(
    node: node,
    id: id,
    type: 'dir',
    active: active,
    enabled: enabled,
    available: avail,
    total: total,
    used: used,
  );
  DemandObservation? observe(
    StoragePool p, {
    List<StoragePool>? rows,
    List<Node> roster = nodes,
    bool complete = true,
    bool exact = true,
  }) => DemandObservation.fromAccepted(
    anchor: p,
    inventory: Inventory(
      nodes: roster,
      guests: [],
      fetchedAt: at,
      haLocationIdentitiesConsistent: exact,
    ),
    pools: rows ?? [p],
    complete: complete,
  );
  test(
    'single exact active pool on online node; never sums or derives availability',
    () {
      final p = pool(avail: 13);
      final report = observe(
        p,
        rows: [
          pool(node: 'beta', avail: 80),
          p,
        ],
      )!;
      expect(
        (report.node, report.pool, report.available, report.inventoryAt),
        ('alpha', 'bulk', 13, at),
      );
      expect(observe(pool())!.available, 0);
      expect(observe(pool(avail: null)), isNull);
      expect(observe(pool(avail: -1)), isNull);
      expect(observe(pool(avail: 101)), isNull);
      expect(observe(pool(active: false)), isNull);
      expect(observe(pool(enabled: false)), isNull);
      expect(observe(pool(total: null, avail: 7))!.available, 7);
      expect(observe(p, rows: [pool(avail: 13)]), isNull);
      expect(observe(p, complete: false), isNull);
      expect(observe(p, exact: false), isNull);
      expect(
        observe(
          p,
          roster: [const Node(name: 'alpha', status: 'offline')],
        ),
        isNull,
      );
      expect(
        observe(
          p,
          roster: [
            ...nodes,
            const Node(name: 'ALPHA', status: 'online'),
          ],
        ),
        isNull,
      );
      for (final peer in [
        p,
        pool(id: 'BULK'),
        pool(id: ' bulk '),
        pool(node: 'Alpha'),
        pool(node: 'ghost'),
      ]) {
        expect(observe(p, rows: [p, peer]), isNull);
      }
    },
  );
  test('raw numeric and active flag coercions cannot become evidence', () {
    for (final bad in [
      {'active': 2},
      {'node': 'ALPHA'},
      {'enabled': 'sometimes'},
      {'avail': 1e25},
      {'avail': 1.5},
      {'total': 'bogus'},
      {'avail': '3'},
    ]) {
      final parsed = StoragePool.fromApi({
        'storage': 'bulk',
        'active': 1,
        'avail': 9,
        ...bad,
      }, node: 'alpha');
      expect(observe(parsed), isNull, reason: bad.toString());
    }
  });
  DemandLine line(
    String count,
    String size,
    DemandUnit unit, [
    DemandPart part = DemandPart.disks,
  ]) => DemandLine(part, count, size, unit);
  DemandResult? calc(
    int avail,
    List<DemandLine> lines, {
    String reserve = '0',
    DemandUnit unit = DemandUnit.mib,
  }) => DemandResult.calculate(
    available: avail,
    lines: lines,
    reserve: reserve,
    reserveUnit: unit,
  );
  test(
    'exact binary units, explicit reserve, signed difference including equality and zero',
    () {
      const m = 1048576;
      final lines = [
        line('2', '3', DemandUnit.gib),
        line('3', '2', DemandUnit.mib, DemandPart.volumes),
      ];
      final want = (6144 + 6 + 7) * m;
      final output = calc(want + 1, lines, reserve: '7')!;
      expect(
        (output.demand, output.reserve, output.total, output.balance),
        (6150 * m, 7 * m, want, 1),
      );
      expect(calc(want, lines, reserve: '7')!.balance, 0);
      expect(calc(0, lines, reserve: '7')!.balance, -want);
      expect(calc(0, [line('0', '75', DemandUnit.mib)])!.total, 0);
    },
  );
  test(
    'reject invalid, ambiguous, oversized and overflowing scenarios atomically',
    () {
      for (final inputs in [
        <DemandLine>[],
        [line('1', '1', DemandUnit.mib), line('2', '5', DemandUnit.mib)],
        [line('999999', '999999999999', DemandUnit.gib)],
        [line('1000000', '1', DemandUnit.mib)],
        [line('1', '-1', DemandUnit.mib)],
        [line('1', '1.2', DemandUnit.mib)],
        [line('', '1', DemandUnit.mib)],
        [line('1', '1e3', DemandUnit.mib)],
        [line('1', '2\n', DemandUnit.mib)],
        [line('1', '8589934592', DemandUnit.mib)],
      ]) {
        expect(calc(5, inputs), isNull);
      }
      final near = [line('1', '8589934591', DemandUnit.mib)];
      expect(calc(0, near), isNotNull);
      expect(calc(0, near, reserve: '1'), isNull);
      expect(calc(-1, near), isNull);
      expect(calc(0, near, reserve: 'not a number'), isNull);
    },
  );
}
