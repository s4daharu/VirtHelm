enum StorageMediaKind {
  iso('iso', 'ISO images'),
  template('vztmpl', 'Container templates');

  const StorageMediaKind(this.content, this.label);
  final String content;
  final String label;
}

typedef StorageMediaFile = ({String name, int? sizeBytes});

final class StorageMedia {
  const StorageMedia._(this.files, this.partial);

  static const maxRows = 256;
  static final _node = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static final _storage = RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,63}$');
  static final _filename = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.+ -]{0,159}$');

  final List<StorageMediaFile> files;
  final bool partial;

  static bool validLocation(String node, String storage) =>
      _node.hasMatch(node) && _storage.hasMatch(storage);

  factory StorageMedia.fromRows(
    List<Object?> rows, {
    required String storage,
    required StorageMediaKind kind,
  }) {
    final byName = <String, StorageMediaFile>{};
    final seen = <String>{};
    var partial = rows.length > maxRows;
    final prefix = '$storage:${kind.content}/';
    for (final row in rows.take(maxRows)) {
      final id = row is Map ? row['volid'] : null;
      if (row is! Map ||
          id is! String ||
          id.length > prefix.length + 160 ||
          !id.startsWith(prefix)) {
        partial = true;
        continue;
      }
      final name = id.substring(prefix.length);
      if (!_filename.hasMatch(name) || name.endsWith(' ')) {
        partial = true;
        continue;
      }
      final duplicate = !seen.add(name);
      if (duplicate) byName.remove(name);
      if (duplicate ||
          (row['content'] != null && row['content'] != kind.content)) {
        partial = true;
        continue;
      }
      final bytes = row['size'];
      byName[name] = (
        name: name,
        sizeBytes: bytes is int && bytes >= 0 ? bytes : null,
      );
    }
    return StorageMedia._(
      List.unmodifiable(
        byName.values.toList()..sort((a, b) => a.name.compareTo(b.name)),
      ),
      partial,
    );
  }
}
