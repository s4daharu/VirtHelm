typedef NodeDisk = ({
  String name,
  int? sizeBytes,
  String? reportedUse,
  bool? gpt,
});

final class NodeDisks {
  const NodeDisks._(this.rows, this.partial, {this.overLimit = false});

  static const maxRows = 256;
  static const maxScanRows = 1024;
  static final _device = RegExp(r'^/dev/([A-Za-z0-9][A-Za-z0-9_.-]{0,63})$');
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  final List<NodeDisk> rows;
  final bool partial;
  final bool overLimit;

  static bool isNodeName(String value) => _nodeName.hasMatch(value);

  factory NodeDisks.fromRows(List<Object?> body) {
    if (body.length > maxScanRows) {
      return const NodeDisks._([], true, overLimit: true);
    }
    final rows = <String, NodeDisk>{};
    final seen = <String>{};
    var partial = body.length > maxRows;
    for (var index = 0; index < body.length; index++) {
      final row = body[index];
      final path = row is Map ? row['devpath'] : null;
      final name = path is String ? _device.firstMatch(path)?.group(1) : null;
      if (row is! Map || name == null) {
        partial = true;
        continue;
      }
      final duplicate = !seen.add(name);
      if (duplicate) rows.remove(name);
      if (duplicate || row['parent'] != null) {
        partial = true;
        continue;
      }
      // Check identities in the tail without adding them to the visible list.
      if (index >= maxRows) continue;
      final size = row['size'];
      final gpt = row['gpt'];
      rows[name] = (
        name: name,
        sizeBytes: size is int && size > 0 ? size : null,
        reportedUse: switch (row['used']) {
          'LVM' => 'LVM',
          'ZFS' || 'zfs_member' => 'ZFS',
          'partitions' => 'Partitioned',
          'mounted' => 'Mounted',
          'ext4' => 'ext4',
          'xfs' => 'XFS',
          'btrfs' => 'Btrfs',
          'swap' => 'Swap',
          'Device Mapper' => 'Device Mapper',
          _ => null,
        },
        gpt: switch (gpt) {
          bool value => value,
          int value when value == 1 => true,
          int value when value == 0 => false,
          _ => null,
        },
      );
    }
    return NodeDisks._(
      List.unmodifiable(
        rows.values.toList()..sort((a, b) => a.name.compareTo(b.name)),
      ),
      partial,
    );
  }
}
