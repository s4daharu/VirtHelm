import 'models.dart';
import 'storage_content.dart';

/// Built from one observation. Keep the original objects, never refetch or
/// reconstruct a route from a name, an ID, or a position in a filtered list.
class InventorySearch {
  InventorySearch(Inventory inventory, List<StoragePool> storages) {
    // Reject *every* occurrence of a disputed identity before filtering, even
    // when only one name matches the query. Storage IDs are local to a node.
    final unique = <Object, Object?>{};
    void add(Object identity, Object row) {
      unique[identity] = unique.containsKey(identity) ? null : row;
    }

    for (final node in inventory.nodes) {
      add(node.name, node);
    }
    for (final guest in inventory.guests) {
      add(guest.vmid, guest);
    }
    for (final pool in storages) {
      add((pool.node, pool.id), pool);
    }
    for (final target in unique.values) {
      switch (target) {
        case Node node when Node.canFavoriteName(node.name):
          _rows.add((target: node, name: node.name.toLowerCase(), id: ''));
        case Guest guest
            when Node.canFavoriteName(guest.node) &&
                guest.vmid > 0 &&
                (guest.kind == 'qemu' || guest.kind == 'lxc'):
          _rows.add((
            target: guest,
            name: guest.name.toLowerCase(),
            id: guest.vmid.toString(),
          ));
        case StoragePool pool
            when Node.canFavoriteName(pool.node) &&
                StorageContent.validLocation(pool.node, pool.id):
          _rows.add((target: pool, name: pool.id.toLowerCase(), id: ''));
        default:
          _omitted = true;
      }
    }
  }

  final _rows = <({Object target, String name, String id})>[];
  bool _omitted = false;
  bool get omitted => _omitted;

  List<Object> matches(String text) {
    final query = text.trim().toLowerCase();
    final exact = <Object>[];
    final partial = <Object>[];
    for (final row in _rows) {
      if (query.isEmpty || row.name == query || row.id == query) {
        exact.add(row.target);
      } else if (row.name.contains(query) || row.id.contains(query)) {
        partial.add(row.target);
      }
    }
    return exact..addAll(partial);
  }
}
