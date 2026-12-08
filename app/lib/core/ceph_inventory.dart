enum CephInventoryKind { pools, osds }

typedef CephPool = ({
  int id,
  String name,
  String? type,
  int? usedBytes,
  int? placementGroups,
});
typedef CephOsd = ({
  int id,
  String? status,
  bool? inPlacement,
  String? deviceClass,
});

final class CephInventory<T> {
  const CephInventory._(this.rows, this.partial, {this.scanLimited = false});

  final List<T> rows;
  final bool partial;
  final bool scanLimited;

  static const maxPools = 256;
  static const maxPoolScanRows = 1024;
  static const maxTreeEntries = 1024;
  static const maxDepth = 24;
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static final _poolName = RegExp(r'^[A-Za-z0-9_.-]{1,128}$');
  static final _decimal = RegExp(r'^(0|[1-9][0-9]{0,15})$');

  static bool isNodeName(String name) => _nodeName.hasMatch(name);

  static int? _count(Object? value) =>
      value is int && value >= 0 ? value : null;

  // The 8.4 pool API forwards Ceph's numeric IDs as decimal strings.
  static int? _id(Object? value) =>
      _count(value) ??
      (value is String && _decimal.hasMatch(value)
          ? int.tryParse(value)
          : null);

  static CephInventory<CephPool> readPools(List<Object?> rows) {
    if (rows.length > maxPoolScanRows) {
      return const CephInventory._([], true, scanLimited: true);
    }
    final result = <int, CephPool>{};
    final seenIds = <int>{};
    final seenNames = <String>{};
    final visibleIdsByName = <String, int>{};
    var partial = rows.length > maxPools;
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      if (row is! Map) {
        partial = true;
        continue;
      }
      final id = _id(row['pool']);
      final rawName = row['pool_name'];
      final name = rawName is String && _poolName.hasMatch(rawName)
          ? rawName
          : null;
      final duplicateId = id != null && !seenIds.add(id);
      final duplicateName = name != null && !seenNames.add(name);
      if (duplicateId) result.remove(id);
      if (duplicateName) {
        final oldId = visibleIdsByName.remove(name);
        if (oldId != null) result.remove(oldId);
      }
      if (id == null || name == null || duplicateId || duplicateName) {
        partial = true;
        continue;
      }
      if (index >= maxPools) continue;
      visibleIdsByName[name] = id;
      result[id] = (
        id: id,
        name: name,
        type: switch (row['type']) {
          'replicated' => 'Replicated',
          'erasure' => 'Erasure coded',
          _ => null,
        },
        usedBytes: _count(row['bytes_used']),
        placementGroups: _count(row['pg_num']),
      );
    }
    return CephInventory._(
      List.unmodifiable(
        result.values.toList()..sort((a, b) => a.name.compareTo(b.name)),
      ),
      partial,
    );
  }

  static CephInventory<CephOsd> readOsds(List<Object?> roots) {
    final result = <int, CephOsd>{};
    final seen = <int>{};
    var visited = 0;
    var partial = false;
    var scanLimited = false;

    void visit(List<Object?> children, int depth) {
      if (children.isEmpty || scanLimited) return;
      if (depth >= maxDepth) {
        scanLimited = true;
        return;
      }
      for (final child in children) {
        if (visited >= maxTreeEntries) {
          scanLimited = true;
          return;
        }
        visited++;
        if (child is! Map) {
          partial = true;
          continue;
        }
        final descendants = child['children'];
        final type = child['type'];
        if (type is! String || type.isEmpty) partial = true;
        if (type == 'osd') {
          final id = _id(child['id']);
          final name = child['name'];
          final namedId = name is String && name.startsWith('osd.')
              ? _id(name.substring(4))
              : null;
          final mismatchedName =
              child.containsKey('name') && (namedId == null || namedId != id);
          if (mismatchedName) {
            // Keep both claims blocked even if a matching row appears later.
            for (final claim in {id, namedId}.whereType<int>()) {
              seen.add(claim);
              result.remove(claim);
            }
            partial = true;
            continue;
          }
          final duplicate = id != null && !seen.add(id);
          if (duplicate) result.remove(id);
          if (id == null || duplicate || descendants != null) {
            partial = true;
            continue;
          }
          result[id] = (
            id: id,
            status: switch (child['status']) {
              'up' => 'Up',
              'down' => 'Down',
              _ => null,
            },
            inPlacement: switch (child['in']) {
              1 || '1' => true,
              0 || '0' => false,
              _ => null,
            },
            deviceClass: switch (child['device_class']) {
              'hdd' => 'HDD',
              'ssd' => 'SSD',
              'nvme' => 'NVMe',
              _ => null,
            },
          );
        } else if (descendants is List) {
          visit(descendants, depth + 1);
          if (scanLimited) return;
        } else if (descendants != null) {
          partial = true;
        }
      }
    }

    visit(roots, 0);
    if (scanLimited) {
      return const CephInventory._([], true, scanLimited: true);
    }
    return CephInventory._(
      List.unmodifiable(
        result.values.toList()..sort((a, b) => a.id.compareTo(b.id)),
      ),
      partial,
    );
  }
}
