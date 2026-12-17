enum NodeDiskMedia {
  nvme('NVMe'),
  ssd('SSD'),
  hdd('HDD'),
  usb('USB'),
  unknown('Unknown'),
  notReported('Not reported'),
  unrecognized('Unrecognized');

  const NodeDiskMedia(this.label);
  final String label;
}

typedef NodeDisk = ({
  String name,
  int? sizeBytes,
  String? reportedUse,
  bool? gpt,
  NodeDiskMedia media,
  int? nominalRpm,
});

final class NodeDisks {
  const NodeDisks._(this.rows, this.partial, {this.overLimit = false});

  static const maxRows = 256;
  static const maxScanRows = 1024;
  static final _device = RegExp(r'^/dev/([A-Za-z0-9][A-Za-z0-9_.-]{0,63})$');
  static final _rpmText = RegExp(r'^[1-9][0-9]{3,4}$');
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  final List<NodeDisk> rows;
  final bool partial;
  final bool overLimit;

  static bool isNodeName(String value) =>
      _nodeName.hasMatch(value) &&
      value != 'Unknown' &&
      value.toLowerCase() != 'localhost';

  static int? _reportedRpm(Object? value) {
    final rpm = switch (value) {
      int count => count,
      String text when _rpmText.hasMatch(text) => int.tryParse(text),
      _ => null,
    };
    // PVE can return a udev decimal string or a nominal sysfs number.
    // Reserved, non-rotating and absent values are not a rotation reading.
    return rpm != null && rpm >= 1025 && rpm <= 65534 ? rpm : null;
  }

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
      final trimmed = path is String ? path.trim() : null;
      final name = trimmed == null
          ? null
          : _device.firstMatch(trimmed)?.group(1);
      if (row is! Map || name == null) {
        partial = true;
        continue;
      }
      final duplicate = !seen.add(name);
      if (duplicate) rows.remove(name);
      // A malformed spelling or partition can still dispute a device
      // identity. The trimmed path above is never used to display a row.
      if (duplicate ||
          path != trimmed ||
          row['parent'] != null ||
          row['type'] == 'partition') {
        partial = true;
        continue;
      }
      // Check identities in the tail without adding them to the visible list.
      if (index >= maxRows) continue;
      final size = row['size'];
      final gpt = row['gpt'];
      final media = switch (row['type']) {
        'nvme' => NodeDiskMedia.nvme,
        'ssd' => NodeDiskMedia.ssd,
        'hdd' => NodeDiskMedia.hdd,
        'usb' => NodeDiskMedia.usb,
        'unknown' => NodeDiskMedia.unknown,
        _ when !row.containsKey('type') => NodeDiskMedia.notReported,
        _ => NodeDiskMedia.unrecognized,
      };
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
        media: media,
        nominalRpm: media == NodeDiskMedia.hdd
            ? _reportedRpm(row['rpm'])
            : null,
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
