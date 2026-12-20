/// Only slot and storage identifiers survive this parse. The normal
/// Configuration display has separate cleaning/truncation semantics and is
/// deliberately not an input here.
typedef GuestStorageSlot = ({String slot, String pool});

final class GuestStorageReferences {
  const GuestStorageReferences._(this.kind, this.slots);
  final String kind;
  final List<GuestStorageSlot> slots;

  static final _key = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$');
  static final _slot = RegExp(
    r'^(ide|sata|scsi|virtio|mp|unused)(0|[1-9][0-9]{0,2})$',
  );
  static final _storageLike = RegExp(
    r'^(ide|sata|scsi|virtio|efidisk|tpmstate|mp|rootfs|unused)',
  );
  // The PVE volume-ID parser requires an ASCII letter first and an
  // alphanumeric final character. Apply identical rules to roster IDs.
  static const _poolPattern = r'[A-Za-z][A-Za-z0-9_.-]{0,62}[A-Za-z0-9]';
  static final _pool = RegExp(
    '^$_poolPattern'
    r'$',
  );
  static bool isExactPoolId(String id) => _pool.hasMatch(id);
  static final _volume = RegExp(
    '^($_poolPattern):'
    r'(?:([1-9][0-9]{2,8})/)?(vm|subvol)-([1-9][0-9]{2,8})-disk-(?:0|[1-9][0-9]{0,4})(?:\.(raw|qcow2|vmdk))?$',
  );
  static final _size = RegExp(r'^[1-9][0-9]{0,14}(?:[KMGT])?$');
  static final _path = RegExp(r'^/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+$');
  static bool _abs(String value) =>
      _path.hasMatch(value) &&
      !value.split('/').any((s) => s == '.' || s == '..');

  static GuestStorageReferences? parse(Map<String, dynamic> raw, String kind) {
    if ((kind != 'qemu' && kind != 'lxc') || raw.length > 256) return null;
    final q = kind == 'qemu';
    final rows = <GuestStorageSlot>[],
        poolSpellings = <String, String>{},
        volumes = <String>{},
        mounts = <String>{};
    var seen = 0;
    for (final entry in raw.entries) {
      final key = entry.key;
      // Reject unrepresentable keys instead of letting an alias disappear
      // during filtering. None of these fields are copied for presentation.
      if (!_key.hasMatch(key) ||
          {'node', 'vmid', 'kind', 'type'}.contains(key.toLowerCase())) {
        return null;
      }
      if (key == 'scsihw' || !_storageLike.hasMatch(key.toLowerCase())) {
        continue;
      }
      if (++seen > 32) return null;
      final match = _slot.firstMatch(key);
      final family = match?.group(1);
      final index = int.tryParse(match?.group(2) ?? '');
      if (family == 'unused' && index != null && index < 256) continue;
      final allowed = q
          ? const {'scsi': 31, 'ide': 4, 'sata': 6, 'virtio': 16}
          : const {'mp': 256};
      if (!(!q && key == 'rootfs') &&
          (family == null ||
              index == null ||
              !allowed.containsKey(family) ||
              index >= allowed[family]!)) {
        return null;
      }
      final value = entry.value;
      if (value is! String ||
          value.isEmpty ||
          value.length > 256 ||
          value.codeUnits.any((c) => c < 33 || c > 126)) {
        return null;
      }
      final parts = value.split(',');
      if (parts.length > 8) return null;
      String? backing, media, mount;
      final keys = <String>{};
      for (var i = 0; i < parts.length; i++) {
        final part = parts[i], eq = part.indexOf('=');
        if (part.isEmpty ||
            (eq < 0 && i != 0) ||
            eq == 0 ||
            (eq >= 0 && eq != part.lastIndexOf('='))) {
          return null;
        }
        final option = eq < 0 ? (q ? 'file' : 'volume') : part.substring(0, eq);
        final v = eq < 0 ? part : part.substring(eq + 1);
        if (v.isEmpty || !keys.add(option)) return null;
        if ((q && option == 'file') || option == 'volume') {
          if (backing != null) return null;
          backing = v;
        } else if (q && option == 'discard' && (v == 'ignore' || v == 'on')) {
          continue;
        } else if (q &&
            (family == 'scsi' || family == 'virtio') &&
            option == 'iothread' &&
            (v == '0' || v == '1')) {
          continue;
        } else if (option == 'size' && _size.hasMatch(v)) {
          continue;
        } else if (q && option == 'media' && (v == 'disk' || v == 'cdrom')) {
          media = v;
        } else if (!q && family == 'mp' && option == 'mp' && _abs(v)) {
          if (!mounts.add(v)) return null;
          mount = v;
        } else if (!q &&
            family == 'mp' &&
            option == 'backup' &&
            (v == '0' || v == '1')) {
          continue;
        } else {
          return null;
        }
      }
      if (backing == null || (!q && family == 'mp' && mount == null)) {
        return null;
      }
      if (q && (media == 'cdrom' || backing == 'none' || backing == 'cdrom')) {
        continue;
      }
      if (!q && _abs(backing)) continue;
      final vol = _volume.firstMatch(backing);
      if (vol == null ||
          (vol.group(2) != null && vol.group(2) != vol.group(4)) ||
          (q && vol.group(3) != 'vm') ||
          !volumes.add(backing.toLowerCase())) {
        return null;
      }
      final pool = vol.group(1)!, folded = pool.toLowerCase();
      if ((poolSpellings[folded] ?? pool) != pool) return null;
      poolSpellings[folded] = pool;
      rows.add((slot: key, pool: pool));
    }
    if (rows.isEmpty) return null;
    rows.sort((a, b) => a.slot.compareTo(b.slot));
    return GuestStorageReferences._(kind, List.unmodifiable(rows));
  }
}
