enum SdnListKind { zones, vnets }

final class SdnIdentity {
  const SdnIdentity({required this.name, this.zone, this.zoneType});

  final String name;
  final String? zone;
  final String? zoneType;
}

final class SdnRunningList {
  const SdnRunningList._(this.entries, this.partial);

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

  factory SdnRunningList.fromRows(SdnListKind kind, List<Object?> rows) {
    final entries = <String, SdnIdentity>{};
    final ambiguous = <String>{};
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
          (kind == SdnListKind.vnets && (type != 'vnet' || zone == null)) ||
          ambiguous.contains(name)) {
        partial = true;
      } else if (entries.remove(name) != null) {
        ambiguous.add(name);
        partial = true;
      } else {
        entries[name] = SdnIdentity(
          name: name,
          zone: kind == SdnListKind.vnets ? zone : null,
          zoneType:
              kind == SdnListKind.zones &&
                  type is String &&
                  _zoneTypes.contains(type)
              ? type
              : null,
        );
      }
    }
    final sorted = entries.values.toList()
      ..sort((a, b) {
        final byZone = (a.zone ?? '').compareTo(b.zone ?? '');
        return byZone != 0 ? byZone : a.name.compareTo(b.name);
      });
    return SdnRunningList._(List.unmodifiable(sorted), partial);
  }
}
