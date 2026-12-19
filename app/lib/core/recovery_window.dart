import 'models.dart';
import 'pbs_snapshot_comparison.dart' show parsePbsIncidentUtc;
import 'restore_test_coverage.dart';
import 'restore_test_record.dart';

const _maxMinutes = 30 * 24 * 60;

int? parseRecoveryWindowMinutes(String input) {
  if (input.isEmpty ||
      input.length > 5 ||
      input[0] == '0' ||
      input.codeUnits.any((c) => c < 48 || c > 57)) {
    return null;
  }
  final n = int.parse(input);
  return n <= _maxMinutes ? n : null;
}

typedef _Evidence = ({
  String volume,
  DateTime created,
  RestoreTestRecord? report,
});
typedef PveWindowRow = ({
  String volume,
  DateTime created,
  Duration age,
  RestoreTestRecord? report,
});
typedef PveRecoveryWindow = ({
  DateTime start,
  DateTime incident,
  List<PveWindowRow> rows,
});

/// Metadata only, for one complete accepted PVE read. Exact local test reports
/// describe evidence available when reviewing, not the state at incident time.
final class PveRecoveryWindowSource {
  PveRecoveryWindowSource._(
    this.kind,
    this.vmid,
    this.node,
    this.storage,
    this.observedAt,
    this._rows,
  );
  final String kind;
  final int vmid;
  final String node;
  final String storage;
  final DateTime observedAt;
  final List<_Evidence> _rows;
  static final _flatFile = RegExp(r'^[A-Za-z0-9._:+-]+$');
  static final _vmSuffix = RegExp(r'\.vma(?:\.(?:zst|gz|lzo))?$');
  static final _ctSuffix = RegExp(r'\.tar(?:\.(?:zst|gz|lzo))?$');

  // This worksheet accepts only two *disjoint* canonical shapes. Never
  // search a nested or malformed PBS path for a plausible vzdump basename.
  // Restrict this to the comparison; ordinary archive browsing is unchanged.
  static bool _displayableVolume(GuestBackupArchive a) {
    final created = a.createdAt;
    if (created == null ||
        created.microsecondsSinceEpoch % Duration.microsecondsPerSecond != 0 ||
        (a.sizeBytes ?? 0) < 0 ||
        a.volid.length > 512 ||
        (a.kind != 'qemu' && a.kind != 'lxc')) {
      return false;
    }
    final prefix = '${a.storage}:backup/';
    if (!a.volid.startsWith(prefix)) return false;
    final path = a.volid.substring(prefix.length);
    final parts = path.split('/');
    if (parts.length == 1) {
      final filePrefix = 'vzdump-${a.kind}-${a.vmid}-';
      final end = (a.kind == 'qemu' ? _vmSuffix : _ctSuffix).firstMatch(path);
      return path.startsWith(filePrefix) &&
          _flatFile.firstMatch(path)?.end == path.length &&
          end != null &&
          end.start > filePrefix.length &&
          end.end == path.length;
    }
    if (parts.length != 3 ||
        parts[0] != (a.kind == 'qemu' ? 'vm' : 'ct') ||
        parts[1] != a.vmid.toString()) {
      return false;
    }
    final stamp = parts[2];
    return stamp.length == 20 &&
        stamp[10] == 'T' &&
        stamp.endsWith('Z') &&
        parsePbsIncidentUtc(
              '${stamp.substring(0, 10)} ${stamp.substring(11, 19)}',
            ) !=
            null;
  }

  static bool supportsListing(GuestBackupArchiveInventory listing) =>
      !listing.incomplete &&
      listing.archives.length <= 500 &&
      listing.archives.every(_displayableVolume);

  static PveRecoveryWindowSource? fromListing({
    required Guest guest,
    required GuestBackupArchiveInventory listing,
    required DateTime observedAt,
    required DateTime reviewedAt,
    required Map<GuestBackupArchive, RestoreTestRecord> reports,
  }) {
    if (reviewedAt.isBefore(observedAt) ||
        !supportsListing(listing) ||
        RestoreTestCoverage.fromListing(
              guest: guest,
              listing: listing,
              observedAt: observedAt,
              reports: reports,
            ) ==
            null) {
      return null;
    }
    final rows = <_Evidence>[];
    for (final archive in listing.archives) {
      final created = archive.createdAt!.toUtc();
      final report = reports[archive];
      if (report != null &&
          restoreTestDayError(report.day, archive, now: reviewedAt) != null) {
        return null;
      }
      rows.add((volume: archive.volid, created: created, report: report));
    }
    rows.sort((a, b) {
      final c = b.created.compareTo(a.created);
      return c != 0 ? c : a.volume.compareTo(b.volume);
    });
    return PveRecoveryWindowSource._(
      guest.kind,
      guest.vmid,
      guest.node,
      listing.storage,
      observedAt.toUtc(),
      List.unmodifiable(rows),
    );
  }

  PveRecoveryWindow? compare(DateTime incident, int minutes) {
    if (minutes < 1 ||
        minutes > _maxMinutes ||
        !incident.isUtc ||
        incident.microsecondsSinceEpoch <= 0 ||
        incident.isAfter(observedAt)) {
      return null;
    }
    final start = incident.subtract(Duration(minutes: minutes));
    return (
      start: start,
      incident: incident,
      rows: List<PveWindowRow>.unmodifiable([
        for (final row in _rows)
          if (!row.created.isBefore(start) && !row.created.isAfter(incident))
            (
              volume: row.volume,
              created: row.created,
              age: incident.difference(row.created),
              report: row.report,
            ),
      ]),
    );
  }
}
