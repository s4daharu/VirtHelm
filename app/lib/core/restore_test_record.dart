import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'models.dart';

const maxRestoreTests = 64;

/// Operator reports are separate from all server evidence and preflight.
enum RestoreTestOutcome {
  failed('Restore failed'),
  restored('Restore succeeded, apps not checked'),
  appFailed('Restore succeeded, app checks failed'),
  appPassed('Restore and app checks passed');

  const RestoreTestOutcome(this.label);
  final String label;
}

typedef RestoreTestRecord = ({String day, RestoreTestOutcome outcome});

bool canReportRestoreTest(GuestBackupArchive archive, {DateTime? now}) {
  final created = archive.createdAt;
  return created != null &&
      created.millisecondsSinceEpoch > 0 &&
      !created.isAfter(now ?? DateTime.now());
}

String? restoreTestDayError(
  String day,
  GuestBackupArchive archive, {
  DateTime? now,
}) {
  final today = (now ?? DateTime.now()).toUtc();
  if (!canReportRestoreTest(archive, now: today)) {
    return 'A valid archive creation time is required.';
  }
  if (!_realDay(day)) return 'Enter a date as YYYY-MM-DD.';
  if (day.compareTo(_utcDay(archive.createdAt!)) < 0) {
    return 'Use the archive creation date or later.';
  }
  if (day.compareTo(_utcDay(today)) > 0) return 'Use today or earlier.';
  return null;
}

String _utcDay(DateTime date) =>
    date.toUtc().toIso8601String().split('T').first;

bool _realDay(String day) {
  if (!RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(day)) return false;
  final date = DateTime.tryParse('${day}T00:00:00Z');
  return date != null && _utcDay(date) == day;
}

/// Match only the same reported metadata, not the archive's contents. Never
/// store raw volume paths, guest/node names, server addresses, or free text.
String restoreTestKey(ConnectionProfile profile, GuestBackupArchive archive) =>
    sha256
        .convert(
          utf8.encode(
            jsonEncode([
              profile.id,
              profile.endpoint,
              profile.allowInvalidCertificates,
              archive.node,
              archive.kind,
              archive.vmid,
              archive.storage,
              archive.volid,
              archive.createdAt?.millisecondsSinceEpoch,
              archive.sizeBytes,
            ]),
          ),
        )
        .toString();

Map<String, RestoreTestRecord> decodeRestoreTests(String? raw) {
  final reports = <String, RestoreTestRecord>{};
  if (raw == null || raw.length > 16384) return reports;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded.containsKey('quarantined') ||
        decoded.length > maxRestoreTests) {
      return reports;
    }
    for (final entry in decoded.entries) {
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(entry.key)) continue;
      if (entry.value case {'day': String day, 'outcome': String outcome}) {
        final value = RestoreTestOutcome.values.asNameMap()[outcome];
        if (value != null && _realDay(day)) {
          reports[entry.key] = (day: day, outcome: value);
        }
      }
    }
  } on FormatException {
    // A malformed preferences value must not be mistaken for a report.
  }
  return reports;
}
