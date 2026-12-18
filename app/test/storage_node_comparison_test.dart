import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/storage_node_comparison.dart';

StoragePool pool(
  String node, {
  String id = 'bulk',
  String type = 'dir',
  int? used = 10,
  int? total = 100,
  int? available = 80,
  bool? shared = false,
  List<String> content = const ['images'],
}) => StoragePool(
  node: node,
  id: id,
  type: type,
  enabled: true,
  active: true,
  shared: shared,
  contentTypes: content,
  used: used,
  total: total,
  available: available,
);
List<Node> nodes(List<String> names) =>
    names.map((n) => Node(name: n, status: 'online')).toList();
void main() {
  test(
    'different node observations stay distinct without merging capacities or flags',
    () {
      final a = pool('a');
      final b = pool(
        'b',
        type: 'nfs',
        shared: true,
        used: 22,
        total: 200,
        content: ['backup', 'secret-field'],
      );
      final report = StorageNodeComparison.evaluate(
        anchor: a,
        nodes: nodes(['b', 'a', 'c']),
        pools: [
          a,
          b,
          pool('c', id: 'other'),
        ],
        partial: false,
      )!;
      expect(report.rows.map((r) => r.node), ['a', 'b', 'c']);
      expect(report.rows.map((r) => r.state), [
        NodeReportState.reported,
        NodeReportState.reported,
        NodeReportState.notReported,
      ]);
      expect(report.rows[1].type, 'nfs');
      expect(report.rows[1].shared, true);
      expect(report.rows[1].used, 22);
      expect(report.rows[1].content, ['backup']);
      expect(report.rows[1].unclassifiedContent, true);
    },
  );
  test('partial scan never labels an unreported node denied or absent', () {
    final a = pool('a');
    final r = StorageNodeComparison.evaluate(
      anchor: a,
      nodes: nodes(['a', 'b']),
      pools: [a],
      partial: true,
    )!;
    expect(r.rows.last.state, NodeReportState.unknown);
    expect(r.partial, true);
  });
  test(
    'ambiguous node or storage identities, similar IDs and stale anchors do not join',
    () {
      final a = pool('a');
      final b = pool('b');
      StorageNodeComparison? report(
        List<String> roster,
        List<StoragePool> rows,
      ) => StorageNodeComparison.evaluate(
        anchor: a,
        nodes: nodes(roster),
        pools: rows,
        partial: false,
      );
      final invalid = pool('a', id: '1-bad');
      expect(
        StorageNodeComparison.evaluate(
          anchor: invalid,
          nodes: nodes(['a']),
          pools: [invalid],
          partial: false,
        ),
        isNull,
      );
      expect(report(['a', 'A'], [a]), isNull);
      expect(report(['a'], [a, pool('a', id: 'bulk ')]), isNull);
      expect(report(['a'], [pool('a')]), isNull);
      final r = report(
        ['a', 'b', 'c', 'C', 'd'],
        [a, b, pool('b '), pool('d', id: 'Bulk')],
      )!;
      expect(r.unresolvedNodes, 2);
      expect(r.rows.map((e) => e.node), ['a', 'b', 'd']);
      expect(r.rows[1].state, NodeReportState.disputed);
      expect(r.rows.last.state, NodeReportState.notReported);
    },
  );
  test('implausible bytes and unsafe metadata stay unknown', () {
    final a = pool(
      'a',
      type: 'path-private-here',
      used: 101,
      total: 100,
      available: 105,
      content: ['images', 'images', 'private-value'],
    );
    final r = StorageNodeComparison.evaluate(
      anchor: a,
      nodes: nodes(['a']),
      pools: [a],
      partial: false,
    )!.rows.single;
    expect((r.used, r.total, r.available), (null, 100, null));
    expect(r.type, isNull);
    expect(r.content, ['images']);
    expect(r.unclassifiedContent, true);
  });
  test(
    'oversized node or storage windows do not compare an arbitrary prefix',
    () {
      final a = pool('a');
      expect(
        StorageNodeComparison.evaluate(
          anchor: a,
          nodes: nodes(List.filled(1025, 'a')),
          pools: [a],
          partial: false,
        ),
        isNull,
      );
      expect(
        StorageNodeComparison.evaluate(
          anchor: a,
          nodes: nodes(['a']),
          pools: List.filled(4097, a),
          partial: false,
        ),
        isNull,
      );
    },
  );
}
