import 'models.dart';
import 'restore_test_record.dart';

/// A device-local projection of one exact PVE archive listing. A matching
/// report means an operator's record exists, not that the archive is verified.
final class RestoreTestCoverage {
  const RestoreTestCoverage._({
    required this.archiveCount,
    required this.reportCount,
    required this.newestAt,
    required this.newestCount,
    required this.reportsAtNewest,
    required this.newestReport,
    required this.withoutReports,
  });

  static const _maxArchives = 500;

  final int archiveCount;
  final int reportCount;
  final DateTime? newestAt;
  final int newestCount;
  final int reportsAtNewest;
  final RestoreTestRecord? newestReport;
  final List<GuestBackupArchive> withoutReports;

  static RestoreTestCoverage? fromListing({
    required Guest guest,
    required GuestBackupArchiveInventory listing,
    required DateTime observedAt,
    required Map<GuestBackupArchive, RestoreTestRecord> reports,
  }) {
    if (guest.isTemplate ||
        listing.incomplete ||
        listing.archives.length > _maxArchives) {
      return null;
    }
    final volumes = <String>{};
    final without = <GuestBackupArchive>[];
    var reportCount = 0;
    DateTime? newestAt;
    var newestCount = 0;
    var reportsAtNewest = 0;
    RestoreTestRecord? newestReport;
    for (final archive in listing.archives) {
      final created = archive.createdAt?.toUtc();
      if (archive.node != guest.node ||
          archive.kind != guest.kind ||
          archive.vmid != guest.vmid ||
          archive.storage != listing.storage ||
          !archive.volid.startsWith('${listing.storage}:backup/') ||
          !volumes.add(archive.volid) ||
          created == null ||
          created.millisecondsSinceEpoch <= 0 ||
          created.isAfter(observedAt)) {
        // Never choose a newest archive or claim report coverage if even one
        // archive in the bounded window cannot participate.
        return null;
      }
      final report = reports[archive];
      if (report == null) {
        without.add(archive);
      } else {
        reportCount++;
      }
      if (newestAt == null || created.isAfter(newestAt)) {
        newestAt = created;
        newestCount = 1;
        reportsAtNewest = report == null ? 0 : 1;
        newestReport = report;
      } else if (created.isAtSameMomentAs(newestAt)) {
        newestCount++;
        if (report != null) reportsAtNewest++;
        newestReport = null;
      }
    }
    return RestoreTestCoverage._(
      archiveCount: listing.archives.length,
      reportCount: reportCount,
      newestAt: newestAt,
      newestCount: newestCount,
      reportsAtNewest: reportsAtNewest,
      newestReport: newestReport,
      withoutReports: List.unmodifiable(without),
    );
  }
}
