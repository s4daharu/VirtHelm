import 'pbs_browser.dart' show PbsVerification;

/// Formats only the fixed, non-identifying fields of one accepted row. The
/// caller must own and recheck the active snapshot scope on preview and copy.
String? buildPbsSnapshotHandoff({
  required DateTime reportedAt,
  required PbsVerification verification,
  required bool? protection,
}) {
  if (!reportedAt.isUtc ||
      reportedAt.year < 1970 ||
      reportedAt.year > 9999 ||
      reportedAt.millisecond != 0 ||
      reportedAt.microsecond != 0) {
    return null;
  }
  final utc = reportedAt
      .toIso8601String()
      .substring(0, 19)
      .replaceFirst('T', ' ');
  final reportedVerification = switch (verification) {
    PbsVerification.passed => 'Passed',
    PbsVerification.failed => 'Failed',
    PbsVerification.notReported => 'Not reported',
    PbsVerification.unrecognized => 'Unrecognized',
  };
  final reportedProtection = switch (protection) {
    true => 'Protected',
    false => 'Not protected',
    null => 'Not reported',
  };
  return [
    'PBS recovery-point handoff',
    'Reported snapshot time: $utc UTC',
    'Reported verification: $reportedVerification',
    'Reported protection: $reportedProtection',
    'These fields were reported by PBS. VirtHelm did not verify or restore this snapshot.',
    'Reconcile the time in an independently confirmed PBS scope (site, datastore, namespace and backup group). The timestamp alone does not identify a snapshot.',
    'Next checks: independently confirm archive and any required key access. Use a separately authorized isolated recovery test. This note is not evidence of recoverability.',
  ].join('\n');
}
