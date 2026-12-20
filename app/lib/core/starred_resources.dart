import 'models.dart';

/// A projection of existing stars into ONE complete observation. Do not resolve
/// a saved identity against another connection, an alias, or a reused VMID.
final class StarredResources {
  const StarredResources._(this.rows, this.unavailable);
  final List<Object> rows;
  final int unavailable;

  static bool _nodeKey(String value) =>
      value.length <= 64 &&
      value.trim() == value &&
      Node.canFavoriteName(value) &&
      value.toLowerCase() != 'unknown' &&
      value.toLowerCase() != 'localhost';

  static bool _guestKey(String key) {
    if (key.length > 80) return false;
    final parts = key.split(':');
    if (parts.length != 3 ||
        (parts.first != 'qemu' && parts.first != 'lxc') ||
        !_nodeKey(parts[1])) {
      return false;
    }
    final id = int.tryParse(parts.last);
    return id != null && id >= 100 && id <= 999999999 && '$id' == parts.last;
  }

  static StarredResources? from(
    Inventory inventory,
    Set<String> nodes,
    Set<String> guests,
  ) {
    if (inventory.nodes.length > 1024 ||
        inventory.guests.length > 10000 ||
        nodes.length + guests.length > 10000 ||
        inventory.malformedGuestRecords != 0 ||
        !inventory.haLocationIdentitiesConsistent ||
        !nodes.every(_nodeKey) ||
        !guests.every(_guestKey)) {
      return null;
    }
    final names = <String>{}, folded = <String>{}, ids = <int>{};
    final rows = <Object>[];
    for (final node in inventory.nodes) {
      if (!_nodeKey(node.name) || !folded.add(node.name.toLowerCase())) {
        return null;
      }
      names.add(node.name);
      if (nodes.contains(node.name)) rows.add(node);
    }
    for (final guest in inventory.guests) {
      if (!names.contains(guest.node) ||
          !ids.add(guest.vmid) ||
          guest.vmid < 100 ||
          guest.vmid > 999999999 ||
          (guest.kind != 'qemu' && guest.kind != 'lxc')) {
        return null;
      }
      if (guests.contains('${guest.kind}:${guest.node}:${guest.vmid}')) {
        rows.add(guest);
      }
    }
    return StarredResources._(
      List.unmodifiable(rows),
      nodes.length + guests.length - rows.length,
    );
  }

  /// Never use a display name as an identity. Ill-formed/control-bearing
  /// names fall back to the printable, exact identifying fields.
  static String label(Object target) {
    if (target is Node) return 'Node · ${target.name}';
    final guest = target as Guest;
    final name = guest.name;
    final printable =
        name.length <= 128 &&
        name.trim().isNotEmpty &&
        !RegExp(r'[\p{C}\p{Zl}\p{Zp}]', unicode: true).hasMatch(name);
    return [
      '${guest.kind.toUpperCase()} ${guest.vmid}',
      if (printable) name,
      guest.node,
    ].join(' · ');
  }
}
