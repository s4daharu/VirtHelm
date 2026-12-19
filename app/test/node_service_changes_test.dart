import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/node_services.dart';
import 'package:virthelm/core/node_service_changes.dart';

void main() {
  final start = DateTime.utc(2026, 12, 19, 10);
  final end = start.add(const Duration(seconds: 4));
  Map<String, Object?> row(
    String id,
    String? activity, {
    String? state,
    String? boot,
  }) => {
    'service': id,
    'active-state': activity,
    'state': state,
    'unit-state': boot,
  };
  ServiceChanges? compare(
    List<Object?> a,
    List<Object?> b, {
    String priorNode = 'alpha',
    String afterNode = 'alpha',
    DateTime? afterAt,
  }) => ServiceChanges.between(
    (node: priorNode, at: start, services: NodeServices.fromRows(a)),
    (node: afterNode, at: afterAt ?? end, services: NodeServices.fromRows(b)),
  );

  test('server-relative aliases and placeholder nodes cannot be compared', () {
    for (final alias in ['localhost', 'LocalHost', 'Unknown']) {
      expect(compare([], [], priorNode: alias, afterNode: alias), isNull);
    }
  });

  test('reported auto-restart execution states remain distinct', () {
    final pair = compare(
      [row('unit', 'activating', state: 'auto-restart')],
      [row('unit', 'activating', state: 'auto-restart-queued')],
    )!;
    expect(pair.rows.single.executionChanged, isTrue);
    expect(pair.rows.single.after!.execution, 'Auto-restart queued');
  });

  test(
    'exact units; known field changes are independent and failed transitions sort first',
    () {
      final x = compare(
        [
          row('b', 'active', state: 'running', boot: 'enabled'),
          row('a', 'active', state: 'running', boot: 'enabled'),
          row('f', 'inactive', state: 'dead', boot: 'disabled'),
          row('missing', 'inactive'),
          row('u', 'provider-value'),
          row('same', 'active', state: 'running', boot: 'enabled'),
        ],
        [
          row('b', 'active', state: 'exited', boot: 'static'),
          row('a', 'inactive', state: 'dead', boot: 'enabled'),
          row('f', 'failed', state: 'auto-restart', boot: 'disabled'),
          row('new', 'failed'),
          row('u', 'active'),
          row('same', 'active', state: 'running', boot: 'enabled'),
        ],
      )!;
      expect(x.rows.map((e) => e.id), ['f', 'a', 'b', 'missing', 'new']);
      expect(x.rows[0].activityChanged, isTrue);
      expect(x.rows[1].failureTransition, isFalse);
      expect(x.rows[2].activityChanged, isFalse);
      expect(x.rows[2].executionChanged, isTrue);
      expect(x.rows[2].bootChanged, isTrue);
      expect(x.rows.last.failureTransition, isFalse);
      expect(x.incompleteUnits, 1);
      expect(x.rows[3].after, isNull);
      expect(x.rows.last.before, isNull);
    },
  );

  test(
    'partial, malformed identities, duplicate, over-limit and non-forward times refuse comparisons',
    () {
      for (final bad in <List<Object?>>[
        [null],
        [row('dup', 'failed'), row('dup', 'active')],
        [row('path/evil', 'failed')],
        List.generate(NodeServices.maxRows + 1, (i) => row('srv$i', 'active')),
        List.filled(NodeServices.maxScanRows + 1, null),
      ]) {
        expect(compare(bad, []), isNull);
        expect(compare([], bad), isNull);
      }
      expect(compare([], [], afterNode: 'Alpha'), isNull);
      expect(compare([], [], afterAt: start), isNull);
      expect(
        compare(
          [],
          [],
          afterAt: start.subtract(const Duration(milliseconds: 1)),
        ),
        isNull,
      );
      expect(compare([], [])!.rows, isEmpty);
    },
  );
}
