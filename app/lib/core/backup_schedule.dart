const _maxBackupReportIdentityRows = 2048;

// Claim identities across the bounded response, even from unreadable rows.
// Only rows in the display window are eligible for projection.
({List<R> rows, int skipped, bool scanLimited})
_uniqueBackupRows<K extends Object, R extends Object>(
  List<Object?> raw,
  int limit,
  K? Function(Object?) identify,
  R? Function(Object?) parse, {
  int scanLimit = _maxBackupReportIdentityRows,
}) {
  if (raw.length > scanLimit) {
    return (rows: <R>[], skipped: 0, scanLimited: true);
  }
  final rows = <K, R>{};
  final seen = <K>{};
  for (final (index, value) in raw.indexed) {
    final id = identify(value);
    if (id == null) continue;
    if (!seen.add(id)) {
      rows.remove(id);
      continue;
    }
    if (index >= limit) continue;
    final row = parse(value);
    if (row != null) rows[id] = row;
  }
  final shown = raw.length > limit ? limit : raw.length;
  return (
    rows: rows.values.toList(),
    skipped: shown - rows.length,
    scanLimited: false,
  );
}

int? _backupVmid(Object? row, String key) {
  final vmid = row is Map ? BackupSchedule._natural(row[key]) : null;
  return vmid != null && vmid >= 100 && vmid < 1000000000 ? vmid : null;
}

enum BackupScheduleTargets { all, allExcept, selected, pool, unknown }

enum BackupRetentionKind { notReported, explicit, unreadable }

final class BackupSchedule {
  const BackupSchedule._({
    required this.id,
    required this.enabled,
    required this.schedule,
    required this.node,
    required this.nodeRestrictionUnreadable,
    required this.storage,
    required this.targets,
    required this.nextRun,
    required this.agendaEnabled,
    required this.agendaNextRun,
    required this.retentionKind,
    required this.retention,
  });

  final String id;
  final bool? enabled;
  final String? schedule;
  final String? node;
  final bool nodeRestrictionUnreadable;
  final String? storage;
  final BackupScheduleTargets targets;
  final DateTime? nextRun;
  // More conservative wire provenance for the local maintenance agenda.
  // Do not change the existing schedule index or other consumers.
  final bool? agendaEnabled;
  final DateTime? agendaNextRun;
  final BackupRetentionKind retentionKind;
  final Map<String, int> retention;

  static const retentionKeys = [
    'keep-all',
    'keep-last',
    'keep-hourly',
    'keep-daily',
    'keep-weekly',
    'keep-monthly',
    'keep-yearly',
  ];

  static final _identifier = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$');
  static final _calendar = RegExp(r'^[A-Za-z0-9 *.,:~_+/=-]{1,128}$');
  static final _vmids = RegExp(r'^\d+(?:[ ,;]+\d+)*$');
  static final _digits = RegExp(r'^\d{1,10}$');

  static String? _safeIdentifier(Object? value) =>
      value is String && _identifier.hasMatch(value) ? value : null;

  static bool? _boolean(Object? value) => switch (value) {
    true || 1 || '1' => true,
    false || 0 || '0' => false,
    _ => null,
  };

  static int? _natural(Object? value) => switch (value) {
    int n when n >= 0 => n,
    String s when _digits.hasMatch(s) => int.tryParse(s),
    _ => null,
  };

  static bool _hasVmidList(Object? value) {
    if (value is int) return value >= 100 && value < 1000000000;
    return value is String &&
        value.length <= 32768 &&
        _vmids.hasMatch(value) &&
        value.split(RegExp(r'[ ,;]+')).every((id) {
          final parsed = int.tryParse(id);
          return parsed != null && parsed >= 100 && parsed < 1000000000;
        });
  }

  static BackupScheduleTargets _targets(Map row) {
    final all = _boolean(row['all']);
    if (row['all'] != null && all == null) return BackupScheduleTargets.unknown;
    final pool = row['pool'];
    final vmid = row['vmid'];
    final exclude = row['exclude'];
    if (pool != null) {
      return _safeIdentifier(pool) != null &&
              all != true &&
              vmid == null &&
              exclude == null
          ? BackupScheduleTargets.pool
          : BackupScheduleTargets.unknown;
    }
    if (all == true && vmid == null) {
      if (exclude == null) return BackupScheduleTargets.all;
      return _hasVmidList(exclude)
          ? BackupScheduleTargets.allExcept
          : BackupScheduleTargets.unknown;
    }
    if (all != true && exclude == null && _hasVmidList(vmid)) {
      return BackupScheduleTargets.selected;
    }
    return BackupScheduleTargets.unknown;
  }

  static (BackupRetentionKind, Map<String, int>) _retention(Map row) {
    final value = row['prune-backups'];
    if (value == null) {
      return (
        row['maxfiles'] == null
            ? BackupRetentionKind.notReported
            : BackupRetentionKind.unreadable,
        const {},
      );
    }
    if (value is! Map || value.isEmpty || value.length > retentionKeys.length) {
      return (BackupRetentionKind.unreadable, const {});
    }
    final counts = <String, int>{};
    for (final entry in value.entries) {
      final key = entry.key;
      if (key is! String || !retentionKeys.contains(key)) {
        return (BackupRetentionKind.unreadable, const {});
      }
      final count = key == 'keep-all'
          ? switch (_boolean(entry.value)) {
              true => 1,
              false => 0,
              null => null,
            }
          : _natural(entry.value);
      if (count == null || count > 1000000) {
        return (BackupRetentionKind.unreadable, const {});
      }
      counts[key] = count;
    }
    if (counts['keep-all'] == 1 && counts.length != 1) {
      return (BackupRetentionKind.unreadable, const {});
    }
    if (counts.remove('keep-all') == 1) counts['keep-all'] = 1;
    if (counts.isEmpty || counts.values.every((count) => count == 0)) {
      return (BackupRetentionKind.unreadable, const {});
    }
    return (BackupRetentionKind.explicit, Map.unmodifiable(counts));
  }

  static BackupSchedule? _fromRow(Object? value) {
    if (value is! Map) return null;
    final id = _safeIdentifier(value['id']);
    if (id == null || (value['type'] != null && value['type'] != 'vzdump')) {
      return null;
    }
    final schedule = value['schedule'];
    final node = _safeIdentifier(value['node']);
    final nextRun = _natural(value['next-run']);
    final enabled = value.containsKey('enabled')
        ? _boolean(value['enabled'])
        : true; // Proxmox's documented default.
    final (retentionKind, retention) = _retention(value);
    final parsedNextRun =
        enabled == true &&
            nextRun != null &&
            nextRun > 0 &&
            nextRun < 4102444800
        ? DateTime.fromMillisecondsSinceEpoch(nextRun * 1000, isUtc: true)
        : null;
    return BackupSchedule._(
      id: id,
      enabled: enabled,
      schedule:
          schedule is String &&
              _calendar.hasMatch(schedule) &&
              schedule.trim().isNotEmpty
          ? schedule
          : null,
      node: node,
      nodeRestrictionUnreadable: value['node'] != null && node == null,
      storage: _safeIdentifier(value['storage']),
      targets: _targets(value),
      nextRun: parsedNextRun,
      agendaEnabled: value['enabled'] is double ? null : enabled,
      agendaNextRun:
          value['next-run'] is int ||
              (nextRun != null && value['next-run'] == nextRun.toString())
          ? parsedNextRun
          : null,
      retentionKind: retentionKind,
      retention: retention,
    );
  }
}

final class BackupScheduleInventory {
  const BackupScheduleInventory._({
    required this.rows,
    required this.fetchedAt,
    required this.skipped,
    required this.truncated,
    required this.scanLimited,
  });

  static const maxRows = 128;
  final List<BackupSchedule> rows;
  final DateTime fetchedAt;
  final int skipped;
  final bool truncated;
  final bool scanLimited;

  factory BackupScheduleInventory.fromRows(
    List<Object?> raw, {
    required DateTime fetchedAt,
  }) {
    final result = _uniqueBackupRows(
      raw,
      maxRows,
      (value) =>
          value is Map ? BackupSchedule._safeIdentifier(value['id']) : null,
      BackupSchedule._fromRow,
    );
    return BackupScheduleInventory._(
      rows: List.unmodifiable(result.rows),
      fetchedAt: fetchedAt,
      skipped: result.skipped,
      scanLimited: result.scanLimited,
      truncated: raw.length > maxRows,
    );
  }
}

/// A narrow view of Proxmox's configured inclusion tree, not backup evidence.
final class BackupCoverageGuest {
  const BackupCoverageGuest._({
    required this.vmid,
    required this.kind,
    required this.volumes,
    this.volumeScanLimited = false,
  });

  final int vmid;
  final String kind;
  final ({int included, int excluded, int unreadable, bool truncated})? volumes;

  final bool volumeScanLimited;

  static const maxVolumes = 64;

  static BackupCoverageGuest? _row(Object? value) {
    if (value is! Map) return null;
    final vmid = _backupVmid(value, 'id');
    final kind = value['type'];
    if (vmid == null ||
        (kind != 'qemu' && kind != 'lxc' && kind != 'unknown')) {
      return null;
    }
    final children = value['children'];
    if (kind == 'unknown' || children is! List) {
      return BackupCoverageGuest._(
        vmid: vmid,
        kind: kind as String,
        volumes: null,
      );
    }
    final result = _uniqueBackupRows<String, bool>(
      children,
      maxVolumes,
      (child) {
        final rawKey = child is Map ? child['id'] : null;
        if (rawKey is! String || rawKey.length > 80) return null;
        final key = rawKey.startsWith('$vmid:')
            ? rawKey.substring('$vmid:'.length)
            : rawKey;
        return BackupSchedule._identifier.hasMatch(key) ? key : null;
      },
      (child) =>
          child is Map ? BackupSchedule._boolean(child['included']) : null,
      scanLimit: 256,
    );
    final included = result.rows.where((flag) => flag).length;
    return BackupCoverageGuest._(
      vmid: vmid,
      kind: kind as String,
      volumeScanLimited: result.scanLimited,
      volumes: result.scanLimited
          ? null
          : (
              included: included,
              excluded: result.rows.length - included,
              unreadable: result.skipped,
              truncated: children.length > maxVolumes,
            ),
    );
  }
}

final class BackupScheduleCoverage {
  const BackupScheduleCoverage._({
    required this.guests,
    required this.skipped,
    required this.truncated,
    required this.scanLimited,
  });

  static const maxGuests = 200;
  final List<BackupCoverageGuest> guests;
  final int skipped;
  final bool truncated;
  final bool scanLimited;

  factory BackupScheduleCoverage.fromRows(List<Object?> raw) {
    final result = _uniqueBackupRows(
      raw,
      maxGuests,
      (value) => _backupVmid(value, 'id'),
      BackupCoverageGuest._row,
    );
    return BackupScheduleCoverage._(
      guests: List.unmodifiable(
        result.rows..sort((a, b) => a.vmid.compareTo(b.vmid)),
      ),
      skipped: result.skipped,
      scanLimited: result.scanLimited,
      truncated: raw.length > maxGuests,
    );
  }
}

final class BackupJobGapGuest {
  const BackupJobGapGuest._(this.vmid, this.kind);

  final int vmid;
  final String kind;
}

/// Configured job membership only. This does not inspect backup archives.
final class BackupJobGapReport {
  const BackupJobGapReport._({
    required this.guests,
    required this.skipped,
    required this.truncated,
    required this.scanLimited,
  });

  static const maxGuests = 500;
  final List<BackupJobGapGuest> guests;
  final int skipped;
  final bool truncated;
  final bool scanLimited;

  factory BackupJobGapReport.fromRows(List<Object?> raw) {
    final result = _uniqueBackupRows(
      raw,
      maxGuests,
      (value) => _backupVmid(value, 'vmid'),
      (value) {
        final vmid = _backupVmid(value, 'vmid');
        final kind = value is Map ? value['type'] : null;
        if (vmid == null || (kind != 'qemu' && kind != 'lxc')) return null;
        return BackupJobGapGuest._(vmid, kind as String);
      },
    );
    return BackupJobGapReport._(
      guests: List.unmodifiable(
        result.rows..sort((a, b) => a.vmid.compareTo(b.vmid)),
      ),
      skipped: result.skipped,
      scanLimited: result.scanLimited,
      truncated: raw.length > maxGuests,
    );
  }
}
