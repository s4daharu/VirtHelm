import 'models.dart';

/// Rows from one filtered guest list. A reference outside this exact observation
/// is never resolved by name, VMID, node alias, or list position.
final class GuestPlacement {
  const GuestPlacement._(this.groups, this.visibleCount, this.templateCount);
  final List<GuestPlacementGroup> groups;
  final int visibleCount;
  final int templateCount;

  static bool supports(Inventory inventory) =>
      inventory.nodes.length <= 1024 &&
      inventory.guests.length <= 10000 &&
      inventory.malformedGuestRecords == 0 &&
      inventory.haLocationIdentitiesConsistent;

  static GuestPlacement? build(Inventory inventory, List<Guest> visible) {
    if (!supports(inventory) || visible.length > inventory.guests.length) {
      return null;
    }
    final aliases = <String, int>{}, names = <String>{};
    for (final n in inventory.nodes) {
      if (n.name.length > 256) return null;
      final folded = n.name.trim().toLowerCase();
      aliases.update(folded, (n) => n + 1, ifAbsent: () => 1);
      if (folded != 'unknown' &&
          n.name.trim() == n.name &&
          Node.isExactTargetName(n.name)) {
        names.add(n.name);
      }
    }
    final all = Set<Guest>.identity()..addAll(inventory.guests);
    final ids = <int, int>{};
    for (final g in inventory.guests) {
      ids.update(g.vmid, (n) => n + 1, ifAbsent: () => 1);
    }
    final seen = Set<Guest>.identity();
    final grouped = <String?, List<GuestPlacementRow>>{};
    int templates = 0;
    for (final g in visible) {
      if (!all.contains(g) || !seen.add(g)) return null;
      final known =
          names.contains(g.node) && aliases[g.node.toLowerCase()] == 1;
      final reason = !known
          ? 'Node missing or ambiguous'
          : ids[g.vmid] != 1
          ? 'Duplicate VMID in inventory'
          : (g.kind != 'qemu' && g.kind != 'lxc') ||
                g.vmid < 100 ||
                g.vmid > 999999999
          ? 'Guest identity not confirmed'
          : null;
      if (g.isTemplate) templates++;
      (grouped[known ? g.node : null] ??= []).add(GuestPlacementRow(g, reason));
    }
    final namesInView = grouped.keys.nonNulls.toList()..sort();
    return GuestPlacement._(
      List.unmodifiable([
        for (final node in <String?>[
          ...namesInView,
          if (grouped.containsKey(null)) null,
        ])
          GuestPlacementGroup(node, List.unmodifiable(grouped[node]!)),
      ]),
      visible.length,
      templates,
    );
  }
}

final class GuestPlacementGroup {
  const GuestPlacementGroup(this.node, this.rows);
  final String? node;
  final List<GuestPlacementRow> rows;
}

final class GuestPlacementRow {
  const GuestPlacementRow(this.guest, this.reason);
  final Guest guest;
  final String? reason;
  Guest? get target => reason == null ? guest : null;
}
