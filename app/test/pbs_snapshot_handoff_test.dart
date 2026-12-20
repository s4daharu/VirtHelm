import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_snapshot_handoff.dart';

void main() {
  test(
    'PBS handoff contains fixed redacted labels and UTC reconciliation instructions',
    () {
      final text = buildPbsSnapshotHandoff(
        reportedAt: DateTime.utc(2026, 12, 5, 12, 34, 56),
        verification: PbsVerification.passed,
        protection: true,
      )!;
      expect(text, contains('Reported snapshot time: 2026-12-05 12:34:56 UTC'));
      expect(text, contains('Reported verification: Passed'));
      expect(text, contains('Reported protection: Protected'));
      expect(text, contains('timestamp alone does not identify a snapshot'));
      expect(text, contains('independently confirmed PBS scope'));
      expect(
        text,
        contains('VirtHelm did not verify or restore this snapshot'),
      );
      expect(text, isNot(contains('UPID')));
    },
  );

  test('PBS handoff keeps every optional report distinct', () {
    String text(PbsVerification verification, bool? protection) =>
        buildPbsSnapshotHandoff(
          reportedAt: DateTime.utc(2026),
          verification: verification,
          protection: protection,
        )!;
    expect(
      text(PbsVerification.failed, false),
      contains('Reported verification: Failed'),
    );
    expect(
      text(PbsVerification.failed, false),
      contains('Reported protection: Not protected'),
    );
    expect(
      text(PbsVerification.unrecognized, null),
      contains('Reported verification: Unrecognized'),
    );
    expect(
      text(PbsVerification.notReported, null),
      contains('Reported verification: Not reported'),
    );
    expect(
      text(PbsVerification.notReported, null),
      contains('Reported protection: Not reported'),
    );
  });

  test(
    'PBS handoff rejects invalid timestamp formats without normalizing them',
    () {
      for (final t in [
        DateTime.utc(1969, 12, 31, 23, 59, 59),
        DateTime.utc(10000),
        DateTime.utc(2026, 1, 1, 0, 0, 0, 0, 1),
        DateTime(2026, 1, 1),
      ]) {
        expect(
          buildPbsSnapshotHandoff(
            reportedAt: t,
            verification: PbsVerification.notReported,
            protection: null,
          ),
          isNull,
          reason: '$t',
        );
      }
      expect(
        buildPbsSnapshotHandoff(
          reportedAt: DateTime.utc(1970),
          verification: PbsVerification.notReported,
          protection: null,
        ),
        contains('1970-01-01 00:00:00 UTC'),
      );
      expect(
        buildPbsSnapshotHandoff(
          reportedAt: DateTime.utc(9999, 12, 31, 23, 59, 59),
          verification: PbsVerification.notReported,
          protection: null,
        ),
        contains('9999-12-31 23:59:59 UTC'),
      );
    },
  );
}
