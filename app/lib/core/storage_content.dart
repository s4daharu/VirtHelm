enum StorageContentKind {
  iso('iso', 'ISO images'),
  template('vztmpl', 'Container templates'),
  vm('images', 'VM volumes', volumeType: 'vm-vol'),
  container('rootdir', 'Container volumes', volumeType: 'ct-vol');

  const StorageContentKind(this.content, this.label, {this.volumeType});
  final String content;
  final String label;
  final String? volumeType;
  bool get installer => volumeType == null;
}

typedef StorageContentEntry = ({String name, int? sizeBytes});

final class StorageContent {
  const StorageContent._(this.entries, this.partial, {this.overLimit = false});

  static const maxRows = 256;
  static const maxScanRows = 1024;
  static final _node = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static final _storage = RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,63}$');
  static final _filename = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.+ -]{0,159}$');

  static final _logicalVolume = RegExp(
    r'^(?:([1-9][0-9]{2,8})/)?((?:vm|base|subvol)-([1-9][0-9]{2,8})-[A-Za-z0-9_][A-Za-z0-9_.+-]{0,125})$',
  );

  final List<StorageContentEntry> entries;
  final bool partial;
  final bool overLimit;

  static bool validLocation(String node, String storage) =>
      _node.hasMatch(node) && _storage.hasMatch(storage);

  factory StorageContent.fromRows(
    List<Object?> rows, {
    required String storage,
    required StorageContentKind kind,
  }) {
    // Do not trust a prefix when an unexamined row might conflict with it.
    if (rows.length > maxScanRows) {
      return const StorageContent._([], true, overLimit: true);
    }
    final byName = <String, StorageContentEntry>{};
    final seen = <String>{};
    var partial = rows.length > maxRows;
    final prefix = kind.installer ? '$storage:${kind.content}/' : '$storage:';
    for (final row in rows) {
      final id = row is Map ? row['volid'] : null;
      if (row is! Map ||
          id is! String ||
          id.length > prefix.length + 160 ||
          !id.startsWith(prefix)) {
        partial = true;
        continue;
      }
      final suffix = id.substring(prefix.length);
      final volume = kind.installer ? null : _logicalVolume.firstMatch(suffix);
      final name = kind.installer ? suffix : volume?.group(2);
      if (name == null ||
          (kind.installer &&
              (!_filename.hasMatch(name) || name.endsWith(' ')))) {
        partial = true;
        continue;
      }
      final duplicate = !seen.add(name);
      if (duplicate) byName.remove(name);
      if (duplicate ||
          (row['content'] != null && row['content'] != kind.content) ||
          (volume != null &&
              ((volume.group(1) != null &&
                      volume.group(1) != volume.group(3)) ||
                  (row['vmid'] != null &&
                      row['vmid'] != int.parse(volume.group(3)!)) ||
                  (row['vtype'] != null && row['vtype'] != kind.volumeType)))) {
        partial = true;
        continue;
      }
      final bytes = row['size'];
      byName[name] = (
        name: name,
        sizeBytes: bytes is int && bytes >= 0 ? bytes : null,
      );
    }
    return StorageContent._(
      List.unmodifiable(
        (byName.values.toList()..sort((a, b) => a.name.compareTo(b.name))).take(
          maxRows,
        ),
      ),
      partial,
    );
  }
}
