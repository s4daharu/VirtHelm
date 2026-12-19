import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_package_comparison.dart';
import 'package:virthelm/core/node_versions.dart';

void main() {
  Map<String, String> row(String name, String version) => {
    'Package': name,
    'CurrentState': 'Installed',
    'OldVersion': version,
    'Version': 'candidate-only',
  };
  test(
    'reports string equality only and never infers globally absent or ordered versions',
    () {
      final a = NodeVersions.fromRows([
        row('same', '1:2~rc'),
        row('diff', '11'),
        row('a', '2'),
      ]);
      final b = NodeVersions.fromRows([
        row('same', '1:2~rc'),
        row('diff', '2'),
        row('b', '1'),
      ]);
      final result = NodePackageComparison.evaluate(a, b)!;
      expect([result.differing, result.equal, result.oneList], [1, 1, 2]);
      expect(result.rows.first, (
        name: 'diff',
        source: '11',
        peer: '2',
        kind: PackagePairKind.differing,
      ));
      expect(result.rows.last, (
        name: 'b',
        source: null,
        peer: '1',
        kind: PackagePairKind.oneList,
      ));
      expect(
        NodePackageComparison.evaluate(
          NodeVersions.fromRows([]),
          NodeVersions.fromRows([]),
        )!.rows,
        isEmpty,
      );
    },
  );
  test(
    'partial, disputed and truncated source or peer cannot imply an absent package',
    () {
      final source = NodeVersions.fromRows([row('chosen', '1')]);
      for (final other in [
        NodeVersions.fromRows([
          {
            'Package': 'chosen',
            'CurrentState': 'Installed',
            'Version': 'candidate-only',
          },
        ]),
        NodeVersions.fromRows([
          row('chosen', '1'),
          for (var i = 0; i < NodeVersions.maxRows; i++) row('other-$i', '1'),
          row('chosen', '2'),
        ]),
        NodeVersions.fromRows(
          List.filled(NodeVersions.maxScanRows + 1, row('chosen', '1')),
        ),
      ]) {
        expect(NodePackageComparison.evaluate(source, other), isNull);
        expect(NodePackageComparison.evaluate(other, source), isNull);
      }
    },
  );
  test(
    'only exact unambiguous peer identities may be chosen from a bounded roster',
    () {
      Inventory list(List<String> names) => Inventory.fromResources([
        for (final name in names)
          {
            'type': 'node',
            'node': name,
            'status': name == 'down' ? 'offline' : 'online',
          },
      ]);
      expect(NodePackageComparison.peers(list(['a', 'b', 'down']), 'a'), ['b']);
      for (final names in [
        ['a', 'b', 'A'],
        ['a', 'b', ' b'],
        ['a', 'b', 'localhost'],
        ['a', 'b', for (var i = 0; i < 1023; i++) 'n-$i'],
      ]) {
        expect(NodePackageComparison.peers(list(names), 'a'), isEmpty);
      }
      final uncertain = Inventory.fromResources([
        {'type': 'node', 'node': 'a', 'status': 'online', 'id': 'node/b'},
        {'type': 'node', 'node': 'b', 'status': 'online'},
      ]);
      expect(NodePackageComparison.peers(uncertain, 'a'), isEmpty);
    },
  );
}
