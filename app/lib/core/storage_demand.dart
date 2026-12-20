import 'models.dart';
import 'storage_content.dart';

/// Exact workstation arithmetic across Dart targets. Refuse larger observations
/// rather than round a byte, truncate a line or return a partial calculation.
const demandByteLimit = 9007199254740991;

final class DemandObservation {
  const DemandObservation._(
    this.node,
    this.pool,
    this.available,
    this.inventoryAt,
  );
  final String node, pool;
  final int available;
  final DateTime inventoryAt;

  /// The caller supplies one accepted storage read and its owning inventory,
  /// not rows fetched separately or a synthetic sum of shared storage.
  static DemandObservation? fromAccepted({
    required StoragePool anchor,
    required Inventory inventory,
    required List<StoragePool> pools,
    required bool complete,
  }) {
    if (!complete ||
        inventory.malformedGuestRecords != 0 ||
        !inventory.haLocationIdentitiesConsistent ||
        inventory.nodes.length > 1024 ||
        pools.length > 4096 ||
        !anchor.demandFieldsExact ||
        anchor.active != true ||
        anchor.enabled == false) {
      return null;
    }
    final available = anchor.available, total = anchor.total;
    if (available == null ||
        available < 0 ||
        available > demandByteLimit ||
        (total != null && (total < 0 || available > total))) {
      return null;
    }
    final roster = <String, Node>{};
    final aliases = <String>{};
    for (final node in inventory.nodes) {
      if (node.name.length > 63 ||
          !Node.isExactTargetName(node.name) ||
          node.name.trim() != node.name ||
          !aliases.add(node.name.toLowerCase())) {
        return null;
      }
      roster[node.name] = node;
    }
    if (roster[anchor.node]?.status != 'online') return null;
    final claimed = <(String, String)>{};
    var owned = false;
    for (final row in pools) {
      if (!roster.containsKey(row.node) ||
          row.id.length > 64 ||
          row.id.trim() != row.id ||
          !StorageContent.validLocation(row.node, row.id) ||
          !claimed.add((row.node, row.id.toLowerCase()))) {
        return null;
      }
      if (identical(row, anchor)) owned = true;
    }
    return owned
        ? DemandObservation._(
            anchor.node,
            anchor.id,
            available,
            inventory.fetchedAt.toUtc(),
          )
        : null;
  }
}

enum DemandPart {
  disks('VM disks'),
  volumes('Container volumes'),
  copies('Additional copies');

  const DemandPart(this.label);
  final String label;
}

enum DemandUnit {
  mib('MiB', 1048576),
  gib('GiB', 1073741824);

  const DemandUnit(this.label, this.factor);
  final String label;
  final int factor;
}

final class DemandLine {
  const DemandLine(this.part, this.count, this.size, this.unit);
  final DemandPart part;
  final String count, size;
  final DemandUnit unit;
}

final class DemandResult {
  const DemandResult._(this.demand, this.reserve, this.total, this.balance);
  final int demand, reserve, total, balance;
  static BigInt? _whole(String text, int digits) {
    if (text.isEmpty ||
        text.length > digits ||
        text.codeUnits.any((c) => c < 48 || c > 57)) {
      return null;
    }
    return BigInt.parse(text);
  }

  static DemandResult? calculate({
    required int available,
    required List<DemandLine> lines,
    required String reserve,
    required DemandUnit reserveUnit,
  }) {
    if (available < 0 ||
        available > demandByteLimit ||
        lines.isEmpty ||
        lines.length > DemandPart.values.length) {
      return null;
    }
    final limit = BigInt.from(demandByteLimit);
    final buffer = _whole(reserve, 12);
    if (buffer == null) return null;
    final reserveBytes = buffer * BigInt.from(reserveUnit.factor);
    var volume = BigInt.zero;
    final seen = <DemandPart>{};
    for (final line in lines) {
      if (!seen.add(line.part)) return null;
      final q = _whole(line.count, 6), size = _whole(line.size, 12);
      if (q == null || size == null) return null;
      volume += q * size * BigInt.from(line.unit.factor);
    }
    final need = volume + reserveBytes;
    if (need > limit) return null;
    return DemandResult._(
      volume.toInt(),
      reserveBytes.toInt(),
      need.toInt(),
      (BigInt.from(available) - need).toInt(),
    );
  }
}
