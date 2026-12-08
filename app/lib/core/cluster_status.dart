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
    required this.conflictingResponders,
    this.overLimit = false,
  });

  static const maxRows = 256;
  static const maxScanRows = 1024;
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static final _countPattern = RegExp(r'^\d{1,5}$');

  final ClusterQuorumState quorum;
  final int? configuredNodes;
  final List<ClusterStatusNode> nodes;
  final int omittedRecords;
  final bool truncated;
  final bool overLimit;
  final bool conflictingResponders;

  bool get incomplete =>
      truncated ||
      conflictingResponders ||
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
    if (rows.length > maxScanRows) {
      return const ClusterStatusObservation._(
        quorum: ClusterQuorumState.notReported,
        configuredNodes: null,
        nodes: [],
        omittedRecords: 0,
        truncated: true,
        conflictingResponders: false,
        overLimit: true,
      );
    }
    var quorum = ClusterQuorumState.notReported;
    int? configuredNodes;
    var clusterEntries = 0;
    var omitted = 0;
    final nodes = <String, ClusterStatusNode>{};
    final ambiguous = <String>{};
    final displayNames = <String>{};
    void omitIdentity(String name) {
      ambiguous.add(name);
      if (nodes.remove(name) != null) omitted++;
    }

    for (var index = 0; index < rows.length; index++) {
      final value = rows[index];
      if (value is! Map) {
        omitted++;
        continue;
      }
      final type = value['type'];
      final id = value['id'];
      final name = value['name'];
      final idName = id is String && id.startsWith('node/')
          ? id.substring(5)
          : null;
      if (type == 'cluster' || id == 'cluster') {
        // A malformed row may dispute both cluster and node identities.
        if (idName != null && _nodeName.hasMatch(idName)) omitIdentity(idName);
        if (type == 'node' && name is String && _nodeName.hasMatch(name)) {
          omitIdentity(name);
        }
        clusterEntries++;
        if (clusterEntries > 1) {
          quorum = ClusterQuorumState.conflicting;
          configuredNodes = null;
          omitted++;
        } else if (type != 'cluster' || id != 'cluster') {
          omitted++;
        } else if (index < maxRows) {
          quorum = switch (_flag(value['quorate'])) {
            true => ClusterQuorumState.quorate,
            false => ClusterQuorumState.notQuorate,
            null => ClusterQuorumState.notReported,
          };
          configuredNodes = _count(value['nodes']);
        }
        continue;
      }
      if (type != 'node' ||
          name is! String ||
          !_nodeName.hasMatch(name) ||
          idName != name) {
        omitted++;
        if (idName != null && _nodeName.hasMatch(idName)) omitIdentity(idName);
        if (type == 'node' && name is String && _nodeName.hasMatch(name)) {
          omitIdentity(name);
        }
      } else if (ambiguous.contains(name)) {
        omitted++;
      } else if (nodes.containsKey(name)) {
        omitted++;
        omitIdentity(name);
      } else {
        if (index < maxRows) displayNames.add(name);
        nodes[name] = ClusterStatusNode(
          name: name,
          online: _flag(value['online']),
          responding: _flag(value['local']),
        );
      }
    }
    final truncated = rows.length > maxRows;
    final conflictingResponders =
        nodes.values.where((node) => node.responding == true).take(2).length ==
        2;
    final ordered = [
      for (final node in nodes.values.where(
        (node) => displayNames.contains(node.name),
      ))
        if ((truncated || conflictingResponders) && node.responding == true)
          ClusterStatusNode(
            name: node.name,
            online: node.online,
            responding: null,
          )
        else
          node,
    ]..sort((a, b) => a.name.compareTo(b.name));
    return ClusterStatusObservation._(
      quorum: quorum,
      configuredNodes: configuredNodes,
      nodes: List.unmodifiable(ordered),
      omittedRecords: omitted,
      truncated: truncated,
      conflictingResponders: conflictingResponders,
    );
  }
}
