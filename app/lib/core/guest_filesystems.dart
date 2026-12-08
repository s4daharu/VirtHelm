import 'guest_network.dart';
import 'models.dart';

const maxGuestFilesystems = 64;
const _maxFilesystemIdentityRows = 256;
const _maxExactBytes = 9007199254740991;
final _controlText = RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');

bool isGuestFilesystemTarget(Guest guest) =>
    guest.kind == 'qemu' && isGuestNetworkTarget(guest);

class GuestFilesystem {
  const GuestFilesystem({
    required this.mountPoint,
    required this.type,
    required this.usedBytes,
    required this.totalBytes,
  });

  final String mountPoint;
  final String? type;
  final int? usedBytes;
  final int? totalBytes;
}

class GuestFilesystemInventory {
  const GuestFilesystemInventory._(
    this.filesystems,
    this.partial, {
    this.scanLimited = false,
  });

  final List<GuestFilesystem> filesystems;
  final bool partial;
  final bool scanLimited;

  factory GuestFilesystemInventory.fromApi(Object? raw) {
    final rows = raw is Map ? raw['result'] : null;
    if (rows is! List) {
      throw const FormatException('Unexpected guest filesystem response.');
    }
    if (rows.length > _maxFilesystemIdentityRows) {
      return const GuestFilesystemInventory._([], true, scanLimited: true);
    }
    final seen = <String>{};
    final disputed = <String>{};
    for (final row in rows.whereType<Map>()) {
      final mount = _text(row['mountpoint'], 256);
      if (mount != null && !seen.add(mount)) disputed.add(mount);
    }
    var partial = rows.length > maxGuestFilesystems || disputed.isNotEmpty;
    final filesystems = <GuestFilesystem>[];
    for (final item in rows.take(maxGuestFilesystems)) {
      final mountPoint = item is Map ? _text(item['mountpoint'], 256) : null;
      if (item is! Map || mountPoint == null) {
        partial = true;
        continue;
      }
      if (disputed.contains(mountPoint)) continue;
      final type = _text(item['type'], 48);
      var used = _bytes(item['used-bytes']);
      var total = _bytes(item['total-bytes']);
      if (type == null ||
          (item.containsKey('used-bytes') && used == null) ||
          (item.containsKey('total-bytes') && total == null)) {
        partial = true;
      }
      if (used != null && total != null && used > total) {
        used = null;
        total = null;
        partial = true;
      }
      filesystems.add(
        GuestFilesystem(
          mountPoint: mountPoint,
          type: type,
          usedBytes: used,
          totalBytes: total,
        ),
      );
    }
    return GuestFilesystemInventory._(List.unmodifiable(filesystems), partial);
  }

  static String? _text(Object? value, int limit) {
    if (value is! String ||
        value.length > limit ||
        value.trim().isEmpty ||
        _controlText.hasMatch(value)) {
      return null;
    }
    return value;
  }

  static int? _bytes(Object? value) =>
      value is int && value >= 0 && value <= _maxExactBytes ? value : null;
}
