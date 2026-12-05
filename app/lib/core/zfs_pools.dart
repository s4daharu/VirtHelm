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
  const ZfsPoolList._(this.pools, this.partial);

  static const maxRows = 256;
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

  static bool isNodeName(String name) => _nodeName.hasMatch(name);

  factory ZfsPoolList.fromRows(List<Object?> rows) {
    final pools = <String, ZfsPoolObservation>{};
    final seen = <String>{};
    var partial = rows.length > maxRows;
    for (final row in rows.take(maxRows)) {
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
