import 'models.dart';
import 'storage_content.dart';

enum NodeReportState { reported, notReported, unknown, disputed }

final class NodeStorageReport {
  const NodeStorageReport(
    this.node,
    this.state, {
    this.type,
    this.enabled,
    this.active,
    this.shared,
    this.content = const [],
    this.unclassifiedContent = false,
    this.used,
    this.total,
    this.available,
  });
  final String node;
  final NodeReportState state;
  final String? type;
  final bool? enabled, active, shared;
  final List<String> content;
  final bool unclassifiedContent;
  final int? used, total, available;

  static const _types = {
    'dir',
    'nfs',
    'cifs',
    'glusterfs',
    'iscsi',
    'iscsidirect',
    'lvm',
    'lvmthin',
    'rbd',
    'cephfs',
    'zfs',
    'zfspool',
    'pbs',
    'btrfs',
    'esxi',
  };
  static const _content = {
    'images',
    'rootdir',
    'backup',
    'iso',
    'vztmpl',
    'snippets',
    'import',
  };
  factory NodeStorageReport.fromPool(StoragePool pool) {
    final rawTotal = pool.total;
    final total = rawTotal != null && rawTotal > 0 ? rawTotal : null;
    int? bytes(int? value) =>
        value != null &&
            value >= 0 &&
            (rawTotal == null || (total != null && value <= total))
        ? value
        : null;
    final known = <String>{};
    var other = pool.contentTypes.length > 32;
    for (final item in pool.contentTypes.take(32)) {
      if (_content.contains(item)) {
        known.add(item);
      } else {
        other = true;
      }
    }
    return NodeStorageReport(
      pool.node,
      NodeReportState.reported,
      type: _types.contains(pool.type) ? pool.type : null,
      enabled: pool.enabled,
      active: pool.active,
      shared: pool.shared,
      content: List.unmodifiable(known.toList()..sort()),
      unclassifiedContent: other,
      used: bytes(pool.used),
      total: total,
      available: bytes(pool.available),
    );
  }
}

final class StorageNodeComparison {
  const StorageNodeComparison._(
    this.id,
    this.anchorNode,
    this.rows,
    this.unresolvedNodes,
    this.partial,
  );
  final String id, anchorNode;
  final List<NodeStorageReport> rows;
  final int unresolvedNodes;
  final bool partial;
  static String _key(String node) => node.trim().toLowerCase();

  /// A name match is not a shared backing store. No cross-node capacity
  /// total is meaningful here; each row belongs to its own observation.
  static StorageNodeComparison? evaluate({
    required StoragePool anchor,
    required List<Node> nodes,
    required List<StoragePool> pools,
    required bool partial,
  }) {
    if (nodes.length > 1024 ||
        pools.length > 4096 ||
        !Node.isExactTargetName(anchor.node) ||
        !StorageContent.validLocation(anchor.node, anchor.id)) {
      return null;
    }
    final roster = <String, List<Node>>{};
    for (final node in nodes) {
      (roster[_key(node.name)] ??= []).add(node);
    }
    final onNode = <String, List<StoragePool>>{};
    for (final row in pools) {
      if (row.id.trim() == anchor.id) {
        (onNode[_key(row.node)] ??= []).add(row);
      }
    }
    final names = roster[_key(anchor.node)];
    final anchors = onNode[_key(anchor.node)];
    if (names == null ||
        names.length != 1 ||
        names.single.name != anchor.node ||
        anchors == null ||
        anchors.length != 1 ||
        !identical(anchors.single, anchor)) {
      return null;
    }
    var unresolved = 0;
    final result = <NodeStorageReport>[];
    for (final entry in roster.entries) {
      final name = entry.value.first.name;
      if (entry.value.length != 1 || !Node.isExactTargetName(name)) {
        unresolved += entry.value.length;
        continue;
      }
      final claims = onNode[entry.key];
      if (claims == null) {
        result.add(
          NodeStorageReport(
            name,
            partial ? NodeReportState.unknown : NodeReportState.notReported,
          ),
        );
      } else if (claims.length != 1 ||
          claims.single.node != name ||
          claims.single.id != anchor.id) {
        result.add(NodeStorageReport(name, NodeReportState.disputed));
      } else {
        result.add(NodeStorageReport.fromPool(claims.single));
      }
    }
    result.sort((a, b) => a.node.compareTo(b.node));
    return StorageNodeComparison._(
      anchor.id,
      anchor.node,
      List.unmodifiable(result),
      unresolved,
      partial,
    );
  }
}
