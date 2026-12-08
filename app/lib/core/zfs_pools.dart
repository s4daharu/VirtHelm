final class ZfsPoolObservation {
  const ZfsPoolObservation({
    required this.name,
    required this.health,
    required this.size,
    required this.allocated,
  });

  final String name;
  final String? health;
  final int? size;
  final int? allocated;
}

final class ZfsPoolList {
  const ZfsPoolList._(this.pools, this.partial, {this.overLimit = false});

  static const maxRows = 256;
  static const maxScanRows = 1024;
  static final _poolName = RegExp(r'^[A-Za-z][A-Za-z0-9_.:-]{0,127}$');
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static const _healthStates = {
    'ONLINE',
    'DEGRADED',
    'FAULTED',
    'OFFLINE',
    'UNAVAIL',
    'REMOVED',
    'SUSPENDED',
  };

  final List<ZfsPoolObservation> pools;
  final bool partial;
  final bool overLimit;

  static bool isNodeName(String name) => _nodeName.hasMatch(name);

  factory ZfsPoolList.fromRows(List<Object?> rows) {
    if (rows.length > maxScanRows) {
      return const ZfsPoolList._([], true, overLimit: true);
    }
    final pools = <String, ZfsPoolObservation>{};
    final seen = <String>{};
    var partial = rows.length > maxRows;
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      final name = row is Map ? row['name'] : null;
      if (name is! String || !_poolName.hasMatch(name) || row is! Map) {
        partial = true;
        continue;
      }
      if (!seen.add(name)) {
        pools.remove(name);
        partial = true;
        continue;
      }
      // Check identities in the tail without adding them to the visible list.
      if (index >= maxRows) continue;
      final health = row['health'];
      final size = row['size'];
      final allocated = row['alloc'];
      final capacity =
          size is int &&
          size > 0 &&
          allocated is int &&
          allocated >= 0 &&
          allocated <= size;
      pools[name] = ZfsPoolObservation(
        name: name,
        health: health is String && _healthStates.contains(health)
            ? health
            : null,
        size: capacity ? size : null,
        allocated: capacity ? allocated : null,
      );
    }
    return ZfsPoolList._(
      List.unmodifiable(
        pools.values.toList()..sort((a, b) => a.name.compareTo(b.name)),
      ),
      partial,
    );
  }
}
