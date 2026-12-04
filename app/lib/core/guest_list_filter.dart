import 'models.dart';

/// Pure, profile-agnostic presentation rules for a single inventory snapshot.
/// The caller supplies the active profile's favorite set.
enum GuestKindFilter { all, qemu, lxc }

enum GuestSort { favorites, name, vmid, cpu, memory }

extension GuestSortLabel on GuestSort {
  String get label => switch (this) {
    GuestSort.favorites => 'Favorites first',
    GuestSort.name => 'Name',
    GuestSort.vmid => 'VMID',
    GuestSort.cpu => 'CPU (high first)',
    GuestSort.memory => 'Memory (high first)',
  };
}

/// In-memory browsing index for one inventory and one favorite selection.
class GuestListIndex {
  GuestListIndex(
    Iterable<Guest> inventory, {
    required bool Function(Guest) isFavorite,
  }) {
    final nodeNames = <String>{};
    final tagNames = <String>{};
    final poolNames = <String>{};
    for (final guest in inventory) {
      nodeNames.add(guest.node);
      tagNames.addAll(guest.tags);
      final pool = guest.pool;
      if (pool != null) poolNames.add(pool);
      _rows.add(_GuestIndexRow(guest, isFavorite(guest), _rows.length));
    }
    nodes = List.unmodifiable(nodeNames.toList()..sort());
    tags = List.unmodifiable(tagNames.toList()..sort(_compareLabel));
    pools = List.unmodifiable(poolNames.toList()..sort(_compareLabel));
  }

  final _rows = <_GuestIndexRow>[];
  late final List<String> nodes;
  late final List<String> tags;
  late final List<String> pools;
  GuestSort? _sort;
  Object? _selection;
  List<Guest> _visible = const [];

  List<Guest> visible({
    String search = '',
    String status = 'all',
    GuestKindFilter kind = GuestKindFilter.all,
    String? node,
    String? tag,
    String? pool,
    GuestSort sort = GuestSort.favorites,
  }) {
    final needle = search.trim().toLowerCase();
    final selection = (needle, status, kind, node, tag, pool, sort);
    if (_selection == selection) return _visible;

    if (_sort != sort) {
      _rows.sort((a, b) => _compareGuests(a, b, sort));
      _sort = sort;
    }

    _visible = List.unmodifiable([
      for (final row in _rows)
        if ((kind == GuestKindFilter.all || row.guest.kind == kind.name) &&
            (node == null || row.guest.node == node) &&
            (tag == null || row.guest.tags.contains(tag)) &&
            (pool == null || row.guest.pool == pool) &&
            row.matchesStatus(status) &&
            (needle.isEmpty ||
                row.searchFields.any((field) => field.contains(needle))))
          row.guest,
    ]);
    _selection = selection;
    return _visible;
  }
}

List<Guest> visibleGuests(
  Iterable<Guest> inventory, {
  required bool Function(Guest) isFavorite,
  String search = '',
  String status = 'all',
  GuestKindFilter kind = GuestKindFilter.all,
  String? node,
  String? tag,
  String? pool,
  GuestSort sort = GuestSort.favorites,
}) => GuestListIndex(inventory, isFavorite: isFavorite).visible(
  search: search,
  status: status,
  kind: kind,
  node: node,
  tag: tag,
  pool: pool,
  sort: sort,
);

class _GuestIndexRow {
  _GuestIndexRow(this.guest, this.favorite, this.ordinal)
    : name = guest.name.toLowerCase(),
      searchFields = [
        guest.name.toLowerCase(),
        guest.vmid.toString(),
        guest.node.toLowerCase(),
        if (guest.pool case final pool?) pool.toLowerCase(),
        ...guest.tags.map((value) => value.toLowerCase()),
      ];

  final Guest guest;
  final bool favorite;
  final int ordinal;
  final String name;
  final List<String> searchFields;

  bool matchesStatus(String status) => switch (status) {
    'favorites' => favorite,
    'running' => !guest.isTemplate && guest.isRunning,
    'stopped' => !guest.isTemplate && guest.isStopped,
    'templates' => guest.isTemplate,
    _ => true,
  };
}

int _compareLabel(String a, String b) {
  final byFolded = a.toLowerCase().compareTo(b.toLowerCase());
  return byFolded != 0 ? byFolded : a.compareTo(b);
}

int _compareGuests(_GuestIndexRow a, _GuestIndexRow b, GuestSort sort) {
  final primary = switch (sort) {
    GuestSort.favorites => (b.favorite ? 1 : 0) - (a.favorite ? 1 : 0),
    GuestSort.name => 0, // The first tie-breaker already compares names.
    GuestSort.vmid => a.guest.vmid.compareTo(b.guest.vmid),
    GuestSort.cpu => _compareMetricDescending(a.guest.cpu, b.guest.cpu),
    GuestSort.memory => _compareMetricDescending(a.guest.mem, b.guest.mem),
  };
  if (primary != 0) return primary;
  final byName = a.name.compareTo(b.name);
  if (byName != 0) return byName;
  final byVmid = a.guest.vmid.compareTo(b.guest.vmid);
  if (byVmid != 0) return byVmid;
  final byKind = a.guest.kind.compareTo(b.guest.kind);
  if (byKind != 0) return byKind;
  final byNode = a.guest.node.compareTo(b.guest.node);
  return byNode != 0 ? byNode : a.ordinal.compareTo(b.ordinal);
}

/// Missing, invalid, and negative telemetry never sorts above valid samples.
int _compareMetricDescending(num? a, num? b) {
  final aValid = a != null && a.isFinite && a >= 0;
  final bValid = b != null && b.isFinite && b >= 0;
  if (!aValid) return bValid ? 1 : 0;
  if (!bValid) return -1;
  return b.compareTo(a);
}
