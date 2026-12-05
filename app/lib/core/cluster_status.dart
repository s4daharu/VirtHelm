enum ClusterQuorumState { quorate, notQuorate, notReported, conflicting }

final class ClusterStatusNode {
  const ClusterStatusNode({
    required this.name,
    required this.online,
    required this.responding,
  });

  final String name;
  final bool? online;
  final bool? responding;
}

/// A server observation, never a mutation, availability or quorum proof.
final class ClusterStatusObservation {
  const ClusterStatusObservation._({
    required this.quorum,
    required this.configuredNodes,
    required this.nodes,
    required this.omittedRecords,
    required this.truncated,
  });

  static const maxRows = 256;
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static final _countPattern = RegExp(r'^\d{1,5}$');

  final ClusterQuorumState quorum;
  final int? configuredNodes;
  final List<ClusterStatusNode> nodes;
  final int omittedRecords;
  final bool truncated;

  bool get incomplete =>
      truncated ||
      omittedRecords > 0 ||
      (configuredNodes != null && configuredNodes != nodes.length);

  static bool? _flag(Object? value) => switch (value) {
    true || 1 || '1' => true,
    false || 0 || '0' => false,
    _ => null,
  };

  static int? _count(Object? value) {
    final number = switch (value) {
      int n => n,
      String s when _countPattern.hasMatch(s) => int.tryParse(s),
      _ => null,
    };
    return number != null && number > 0 && number <= 4096 ? number : null;
  }

  factory ClusterStatusObservation.fromRows(List<Object?> rows) {
    var quorum = ClusterQuorumState.notReported;
    int? configuredNodes;
    var clusterEntries = 0;
    var omitted = 0;
    final nodes = <String, ClusterStatusNode>{};
    final ambiguous = <String>{};
    for (final value in rows.take(maxRows)) {
      if (value is! Map) {
        omitted++;
        continue;
      }
      if (value['type'] == 'cluster') {
        clusterEntries++;
        if (clusterEntries > 1) {
          quorum = ClusterQuorumState.conflicting;
          configuredNodes = null;
          omitted++;
        } else if (value['id'] == 'cluster') {
          quorum = switch (_flag(value['quorate'])) {
            true => ClusterQuorumState.quorate,
            false => ClusterQuorumState.notQuorate,
            null => ClusterQuorumState.notReported,
          };
          configuredNodes = _count(value['nodes']);
        } else {
          omitted++;
        }
        continue;
      }
      final name = value['name'];
      if (value['type'] != 'node' ||
          name is! String ||
          !_nodeName.hasMatch(name) ||
          value['id'] != 'node/$name' ||
          ambiguous.contains(name)) {
        omitted++;
      } else if (nodes.remove(name) != null) {
        ambiguous.add(name);
        omitted += 2;
      } else {
        nodes[name] = ClusterStatusNode(
          name: name,
          online: _flag(value['online']),
          responding: _flag(value['local']),
        );
      }
    }
    final ordered = nodes.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return ClusterStatusObservation._(
      quorum: quorum,
      configuredNodes: configuredNodes,
      nodes: List.unmodifiable(ordered),
      omittedRecords: omitted,
      truncated: rows.length > maxRows,
    );
  }
}
