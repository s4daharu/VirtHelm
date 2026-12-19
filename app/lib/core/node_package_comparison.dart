import 'models.dart';
import 'node_versions.dart';

/// Local comparison of two separately returned, selected APT package lists.
/// Equality here is string equality, not Debian version ordering.
enum PackagePairKind { differing, equal, oneList }

typedef PackagePair = ({
  String name,
  String? source,
  String? peer,
  PackagePairKind kind,
});

final class NodePackageComparison {
  const NodePackageComparison._(this.rows, this.differing, this.equal);
  final List<PackagePair> rows;
  final int differing;
  final int equal;
  int get oneList => rows.length - differing - equal;

  static List<String> peers(Inventory inventory, String source) {
    if (!inventory.haLocationIdentitiesConsistent ||
        inventory.malformedGuestRecords != 0 ||
        inventory.nodes.length > 1024) {
      return const [];
    }
    final seen = <String>{};
    final online = <String>[];
    for (final node in inventory.nodes) {
      if (!Node.isExactTargetName(node.name) ||
          !seen.add(node.name.toLowerCase())) {
        return const [];
      }
      if (node.status == 'online') online.add(node.name);
    }
    if (!online.remove(source)) return const [];
    return List.unmodifiable(online..sort());
  }

  static NodePackageComparison? evaluate(
    NodeVersions source,
    NodeVersions peer,
  ) {
    if (source.partial || peer.partial || source.overLimit || peer.overLimit) {
      return null;
    }
    final left = {for (final r in source.packages) r.name: r.installedVersion};
    final right = {for (final r in peer.packages) r.name: r.installedVersion};
    final names = {...left.keys, ...right.keys};
    final rows = <PackagePair>[];
    var equal = 0;
    var differing = 0;
    for (final name in names) {
      final a = left[name];
      final b = right[name];
      final kind = a == null || b == null
          ? PackagePairKind.oneList
          : a == b
          ? PackagePairKind.equal
          : PackagePairKind.differing;
      if (kind == PackagePairKind.differing) differing++;
      if (kind == PackagePairKind.equal) equal++;
      rows.add((name: name, source: a, peer: b, kind: kind));
    }
    rows.sort((a, b) {
      if (a.kind == b.kind) return a.name.compareTo(b.name);
      return a.kind.index.compareTo(b.kind.index);
    });
    return NodePackageComparison._(List.unmodifiable(rows), differing, equal);
  }
}
