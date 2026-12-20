import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_snapshot_days.dart';

PbsSnapshot point(DateTime time) => (
  time: time,
  protected: null,
  verification: PbsVerification.notReported,
  reportedSizeBytes: null,
);

void main() {
  test(
    'snapshot days use calendar dates and half-open UTC midnight bounds',
    () {
      final times = [
        DateTime.utc(2024, 3, 6),
        DateTime.utc(2024, 2, 29, 23, 59, 59),
        DateTime.utc(2024, 2, 27, 23, 59, 59),
        DateTime.utc(2024, 2, 29),
        DateTime.utc(2024, 2, 28),
        DateTime.utc(2024, 3, 5, 23, 59, 59),
      ];
      final rows = times.map(point).toList();
      final source = PbsSnapshotDayIndex.fromRows(
        PbsSnapshotRows(items: rows),
      )!;
      rows.clear(); // do not read mutable transport objects at activation
      expect(source.suggestedStart, '2024-02-29');
      final week = source.weekStarting('2024-02-28')!;
      expect(week.map((d) => d.times.length), [1, 2, 0, 0, 0, 0, 1]);
      expect(week[1].times, [times[3], times[1]]);
      expect(week[1].date, DateTime.utc(2024, 2, 29));
      expect(week.last.times, [times.last]);
      expect(() => week[1].times.clear(), throwsUnsupportedError);
      expect(() => week.clear(), throwsUnsupportedError);
      for (final invalid in [
        '2024-02-30',
        '2023-02-29',
        '2024-2-29',
        ' 2024-02-29',
        '2024-02-29\n',
        '1969-12-31',
        '9999-12-26',
      ]) {
        expect(source.weekStarting(invalid), isNull, reason: invalid);
      }
      expect(
        source.weekStarting('9999-12-25')!.last.date,
        DateTime.utc(9999, 12, 31),
      );
      expect(source.weekStarting('1970-01-01')!.length, 7);
    },
  );

  test(
    'snapshot days suppress ambiguous, partial and over-limit receipts, not explicit emptiness',
    () {
      final t = DateTime.utc(2026, 1, 2);
      final p = point(t);
      final full = List.generate(
        pbsMaxVisibleRows,
        (i) => point(t.add(Duration(seconds: i))),
      );
      for (final invalid in [
        PbsSnapshotRows(items: [p], truncated: true),
        PbsSnapshotRows(items: [p], malformed: 1),
        PbsSnapshotRows(items: [p], disputedEpochMicros: {0}),
        PbsSnapshotRows(items: [p, p]),
        PbsSnapshotRows(items: [point(t.add(const Duration(microseconds: 1)))]),
        PbsSnapshotRows(items: [point(DateTime.utc(1969))]),
        PbsSnapshotRows(items: [point(DateTime.utc(10000))]),
        PbsSnapshotRows(items: [point(t.toLocal())]),
        PbsSnapshotRows(
          items: [...full, point(t.add(const Duration(days: 1)))],
        ),
      ]) {
        expect(PbsSnapshotDayIndex.fromRows(invalid), isNull);
      }
      expect(
        PbsSnapshotDayIndex.fromRows(
          const PbsSnapshotRows(items: []),
        )!.suggestedStart,
        isNull,
      );
      expect(
        PbsSnapshotDayIndex.fromRows(
          PbsSnapshotRows(items: [point(DateTime.utc(1970, 1, 2))]),
        )!.suggestedStart,
        '1970-01-01',
      );
      expect(
        PbsSnapshotDayIndex.fromRows(
          const PbsSnapshotRows(items: []),
        )!.weekStarting('2024-03-01')!.every((d) => d.times.isEmpty),
        isTrue,
      );
      expect(
        PbsSnapshotDayIndex.fromRows(
          PbsSnapshotRows(items: full),
        )!.weekStarting('2026-01-02')!.first.times.length,
        pbsMaxVisibleRows,
      );
    },
  );
}
