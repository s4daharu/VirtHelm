import 'models.dart';
import 'storage_content.dart';

enum VolumeMatchState { matched, noReportedId, differentKind, notVisible }

typedef VolumeMatchRow = ({
  String volume,
  int? id,
  VolumeMatchState state,
  String? node,
  bool template,
});

/// One literal field comparison across two accepted observations. It cannot
/// establish ownership, actual attachment or whether a volume is unused.
final class StorageVolumeMatch {
  const StorageVolumeMatch._({
    required this.kind,
    required this.inventoryAt,
    required this.volumeReadAt,
    required this.rows,
  });

  final StorageContentKind kind;
  final DateTime inventoryAt, volumeReadAt;
  final List<VolumeMatchRow> rows;

  String get guestKind => kind == StorageContentKind.vm ? 'VM' : 'Container';

  static StorageVolumeMatch? evaluate({
    required StorageContent volumeList,
    required Inventory inventory,
    required StorageContentKind kind,
    required String storage,
    required String node,
    required DateTime volumeReadAt,
  }) {
    final inventoryAt = inventory.fetchedAt.toUtc();
    if (kind.installer ||
        volumeList.kind != kind ||
        volumeList.storage != storage ||
        volumeList.partial ||
        volumeList.overLimit ||
        volumeList.guestIdsMalformed ||
        volumeList.entries.isEmpty ||
        inventory.malformedGuestRecords != 0 ||
        !inventory.haLocationIdentitiesConsistent ||
        inventory.nodes.length > 256 ||
        inventory.guests.length > 10000 ||
        !volumeReadAt.isUtc ||
        volumeReadAt.isBefore(inventoryAt) ||
        inventoryAt.year < 1970 ||
        volumeReadAt.year > 9999) {
      return null;
    }
    final nodes = <String>{};
    final canonical = <String>{};
    for (final n in inventory.nodes) {
      if (!Node.isExactTargetName(n.name) ||
          !canonical.add(n.name.toLowerCase())) {
        return null;
      }
      nodes.add(n.name);
    }
    if (!nodes.contains(node)) return null;
    final guests = <int, Guest>{};
    for (final g in inventory.guests) {
      if (!nodes.contains(g.node) ||
          g.vmid < 100 ||
          g.vmid > 999999999 ||
          (g.kind != 'qemu' && g.kind != 'lxc') ||
          guests.containsKey(g.vmid)) {
        return null;
      }
      guests[g.vmid] = g;
    }
    final wanted = kind == StorageContentKind.vm ? 'qemu' : 'lxc';
    return StorageVolumeMatch._(
      kind: kind,
      inventoryAt: inventoryAt,
      volumeReadAt: volumeReadAt,
      rows: List.unmodifiable(
        volumeList.entries.map((r) {
          final id = volumeList.reportedGuestIds[r.name];
          final guest = guests[id];
          final state = id == null
              ? VolumeMatchState.noReportedId
              : guest == null
              ? VolumeMatchState.notVisible
              : guest.kind != wanted
              ? VolumeMatchState.differentKind
              : VolumeMatchState.matched;
          return (
            volume: r.name,
            id: id,
            state: state,
            node: state == VolumeMatchState.matched ? guest!.node : null,
            template: state == VolumeMatchState.matched && guest!.isTemplate,
          );
        }),
      ),
    );
  }
}
