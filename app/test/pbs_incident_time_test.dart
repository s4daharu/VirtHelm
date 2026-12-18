import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_snapshot_comparison.dart';

PbsSnapshot point(int sec) => (
  time: DateTime.fromMillisecondsSinceEpoch(sec * 1000, isUtc: true),
  protected: true,
  verification: PbsVerification.failed,
  reportedSizeBytes: null,
);

void main() {
  test(
    'only explicit real whole-second UTC 1970..9999 calendar inputs are admitted',
    () {
      expect(
        parsePbsIncidentUtc('2024-02-29 23:59'),
        DateTime.utc(2024, 2, 29, 23, 59),
      );
      expect(parsePbsIncidentUtc('1970-01-01 00:00:00')?.isUtc, isTrue);
      expect(
        parsePbsIncidentUtc('9999-12-31 23:59:59'),
        DateTime.utc(9999, 12, 31, 23, 59, 59),
      );
      for (final bad in [
        '1969-12-31 23:59:59',
        '2026-02-29 00:00',
        '2026-03-00 00:00',
        '2026-01-01 24:00',
        '2026-01-01 23:60',
        '2026-01-01 23:59:60',
        '2026-01-01 00:00:00+05:30',
        '2026-01-01 00:00Z',
        '2026-1-01 00:00',
        '2026-01-01 00:00\n',
        ' 2026-01-01 00:00',
        '2026-04-31 00:00',
        '2026-13-01 00:00',
      ]) {
        expect(parsePbsIncidentUtc(bad), isNull, reason: bad);
      }
    },
  );
  test('an empty or over-wide input cannot invent a nearby point', () {
    for (final rows in [
      const PbsSnapshotRows(items: []),
      PbsSnapshotRows(items: List.generate(pbsMaxVisibleRows + 1, point)),
    ]) {
      final bounds = PbsSnapshotPairWindow(rows).aroundIncident(point(10).time);
      expect(bounds.atOrBefore, isNull);
      expect(bounds.after, isNull);
    }
  });
  test(
    'incident cutoff finds the nearest loaded timestamps on each side, including equality',
    () {
      final first = point(10), second = point(20), third = point(40);
      final window = PbsSnapshotPairWindow(
        PbsSnapshotRows(items: [third, first, second]),
      );
      final between = window.aroundIncident(point(31).time);
      expect(between.atOrBefore?.snapshot, second);
      expect(between.after?.snapshot, third);
      final exact = window.aroundIncident(second.time);
      expect(exact.atOrBefore?.snapshot, second);
      expect(exact.after?.snapshot, third);
      expect(window.aroundIncident(point(1).time).atOrBefore, isNull);
      expect(window.aroundIncident(point(41).time).after, isNull);
    },
  );

  test(
    'a nearest disputed timestamp withholds evidence instead of substituting a cleaner point',
    () {
      final one = point(10),
          two = point(20),
          three = point(30),
          four = point(40);
      final window = PbsSnapshotPairWindow(
        PbsSnapshotRows(
          items: [one, two, three, three, four],
          disputedEpochMicros: {two.time.microsecondsSinceEpoch},
          truncated: true,
        ),
      );
      final bounds = window.aroundIncident(point(25).time);
      expect(bounds.atOrBefore?.time, two.time);
      expect(bounds.atOrBefore?.snapshot, isNull);
      expect(bounds.after?.time, three.time);
      expect(bounds.after?.snapshot, isNull);
      expect(window.comparableCount, 2);
    },
  );
}
