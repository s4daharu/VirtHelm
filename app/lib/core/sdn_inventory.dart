enum SdnListKind { zones, vnets }

enum SdnViewMode { running, pending }

enum SdnPendingChange { added, edited, removed }

final class SdnIdentity {
  const SdnIdentity({
    required this.name,
    this.zone,
    this.zoneType,
    this.change,
  });

  final String name;
  final String? zone;
  final String? zoneType;
  final SdnPendingChange? change;
}

final class SdnInventoryList {
  const SdnInventoryList._(this.entries, this.partial);

  static const maxRows = 512;
  static final _name = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,15}$');
  static const _zoneTypes = {
    'simple',
    'vlan',
    'qinq',
    'vxlan',
    'evpn',
    'fabrics',
  };

  final List<SdnIdentity> entries;
  final bool partial;

  static String? _identifier(Object? value) =>
      value is String && _name.hasMatch(value) ? value : null;

  factory SdnInventoryList.fromRows(
    SdnListKind kind,
    List<Object?> rows, {
    SdnViewMode mode = SdnViewMode.running,
  }) {
    final entries = <String, SdnIdentity>{};
    final seen = <String>{};
    final pending = mode == SdnViewMode.pending;
    var partial = rows.length > maxRows;
    for (final row in rows.take(maxRows)) {
      if (row is! Map) {
        partial = true;
        continue;
      }
      final zone = _identifier(row['zone']);
      final name = kind == SdnListKind.zones ? zone : _identifier(row['vnet']);
      final type = row['type'];
      if (name == null ||
          (kind == SdnListKind.vnets &&
              (type != 'vnet' || (!pending && zone == null)))) {
        partial = true;
        continue;
      }
      if (!seen.add(name)) {
        entries.remove(name);
        partial = true;
        continue;
      }
      final state = row['state'];
      final change = switch (state) {
        'new' => SdnPendingChange.added,
        'changed' => SdnPendingChange.edited,
        'deleted' => SdnPendingChange.removed,
        _ => null,
      };
      if (pending && change == null) {
        final changes = row['pending'];
        if (state != null ||
            (changes != null && (changes is! Map || changes.isNotEmpty))) {
          partial = true;
        }
        continue;
      }
      entries[name] = SdnIdentity(
        name: name,
        zone: !pending && kind == SdnListKind.vnets ? zone : null,
        zoneType:
            !pending &&
                kind == SdnListKind.zones &&
                type is String &&
                _zoneTypes.contains(type)
            ? type
            : null,
        change: pending ? change : null,
      );
    }
    final sorted = entries.values.toList()
      ..sort((a, b) {
        final byZone = (a.zone ?? '').compareTo(b.zone ?? '');
        return byZone != 0 ? byZone : a.name.compareTo(b.name);
      });
    return SdnInventoryList._(List.unmodifiable(sorted), partial);
  }
}
