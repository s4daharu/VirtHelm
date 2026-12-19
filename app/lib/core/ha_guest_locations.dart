import 'ha_status.dart';
import 'models.dart';

enum HaLocationRelation { different, same, unresolved }

final class HaGuestLocation {
  const HaGuestLocation(
    this.sid,
    this.relation, [
    this.haNode,
    this.inventoryNode,
  ]);

  final String sid;
  final HaLocationRelation relation;
  final String? haNode;
  final String? inventoryNode;
}

/// An intersection of two authorized observations, not a cluster placement map.
final class HaGuestLocations {
  const HaGuestLocations._(this.rows);
  final List<HaGuestLocation> rows;

  static HaGuestLocations? compare(
    HaStatusObservation ha,
    Inventory inventory,
  ) {
    if (ha.truncated ||
        ha.overLimit ||
        ha.omittedRows != 0 ||
        inventory.malformedGuestRecords != 0 ||
        !inventory.haLocationIdentitiesConsistent ||
        inventory.nodes.length > 1024 ||
        inventory.guests.length > 10000) {
      return null;
    }

    final exact = <String>{};
    final aliases = <String, int>{};
    for (final n in inventory.nodes) {
      final raw = n.name;
      if (raw.length > 256) return null;
      final folded = raw.trim().toLowerCase();
      aliases[folded] = (aliases[folded] ?? 0) + 1;
      if (raw.length <= 63 &&
          raw.trim() == raw &&
          Node.isExactTargetName(raw) &&
          folded != 'unknown') {
        exact.add(raw);
      }
    }
    bool corroborated(String? raw) =>
        raw != null &&
        raw.length <= 63 &&
        exact.contains(raw) &&
        aliases[raw.toLowerCase()] == 1;

    final guests = <int, Guest>{};
    final disputed = <int>{};
    for (final guest in inventory.guests) {
      if (guests.containsKey(guest.vmid)) disputed.add(guest.vmid);
      guests[guest.vmid] = guest;
    }
    final services = ha.entries.where((e) => e.kind == HaEntryKind.service);
    final ids = <int>{};
    final rows = <HaGuestLocation>[];
    for (final entry in services) {
      final id = int.parse(entry.guest!.substring(3));
      if (!ids.add(id)) disputed.add(id);
    }
    for (final entry in services) {
      final sid = entry.guest!;
      final id = int.parse(sid.substring(3));
      final guest = guests[id];
      final type = sid.startsWith('ct:') ? 'lxc' : 'qemu';
      if (disputed.contains(id) ||
          guest == null ||
          guest.isTemplate ||
          guest.kind != type ||
          !corroborated(entry.node) ||
          !corroborated(guest.node)) {
        rows.add(HaGuestLocation(sid, HaLocationRelation.unresolved));
      } else {
        rows.add(
          HaGuestLocation(
            sid,
            entry.node == guest.node
                ? HaLocationRelation.same
                : HaLocationRelation.different,
            entry.node,
            guest.node,
          ),
        );
      }
    }
    return HaGuestLocations._(List.unmodifiable(rows));
  }
}
