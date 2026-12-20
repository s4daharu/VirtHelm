import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';

const group = (type: 'ct', id: '101', count: 9007199254740991);
const otherKind = (type: 'vm', id: '101', count: 1);
const zero = (type: 'ct', id: '101', count: 0);

PbsGroupCountSource? capture(
  PbsRows<PbsGroup> rows, {
  PbsGroup picked = group,
}) => PbsGroupCountSource.capture(
  PbsGroupRows(
    items: rows.items,
    malformed: rows.malformed,
    truncated: rows.truncated,
    countScopeUsable: true,
    store: 'vault',
    namespace: 'tenant/books',
  ),
  store: 'vault',
  namespace: 'tenant/books',
  group: picked,
);

PbsSnapshot point(DateTime time) => (
  time: time,
  protected: null,
  verification: PbsVerification.notReported,
  reportedSizeBytes: null,
);

PbsSnapshotCounts? compare(
  PbsGroupCountSource source,
  PbsSnapshotRows rows, {
  String store = 'vault',
  String namespace = 'tenant/books',
  PbsGroup picked = group,
}) => source.compareChild(
  rows,
  store: store,
  namespace: namespace,
  group: picked,
);

void main() {
  test(
    'snapshot counts are exact, preserve explicit zero, and bind one typed group',
    () {
      final values = <PbsGroup>[otherKind, group];
      final source = capture(PbsRows(items: values))!;
      values.clear();
      final p = point(DateTime.utc(2026, 12));
      final child = PbsSnapshotRows(items: [p]);
      expect(compare(source, child), (
        groupReported: 9007199254740991,
        returnedRows: 1,
      ));
      expect(compare(source, child, store: 'Vault'), isNull);
      expect(compare(source, child, namespace: 'tenant'), isNull);
      expect(compare(source, child, picked: otherKind), isNull);
      expect(compare(source, child, picked: zero), isNull);
      expect(
        compare(source, const PbsSnapshotRows(items: []))?.returnedRows,
        0,
      );
      final zeroSource = capture(const PbsRows(items: [zero]), picked: zero)!;
      expect(
        compare(zeroSource, const PbsSnapshotRows(items: []), picked: zero),
        (groupReported: 0, returnedRows: 0),
      );
    },
  );

  test('snapshot counts withhold on parent ambiguity and unsafe metadata', () {
    for (final parent in [
      const PbsRows(items: [group, group]),
      const PbsRows(items: [group, zero]),
      const PbsRows(items: [group], malformed: 1),
      const PbsRows(items: [group], truncated: true),
      const PbsRows(items: [otherKind]),
      const PbsRows(items: [group, (type: 'VM', id: 'invalid', count: 1)]),
      PbsRows(
        items: List.generate(
          pbsMaxVisibleRows + 1,
          (i) => (type: 'ct', id: '$i', count: 1),
        ),
      ),
    ]) {
      expect(capture(parent), isNull);
    }
    for (final count in [null, -1, 9007199254740992]) {
      final picked = (type: 'ct', id: '101', count: count);
      expect(capture(PbsRows(items: [picked]), picked: picked), isNull);
    }
    for (final rows in <PbsRows<PbsGroup>>[
      const PbsGroupRows(
        items: [group],
        countScopeUsable: false,
        store: 'vault',
        namespace: 'tenant/books',
      ),
      const PbsGroupRows(
        items: [group],
        countScopeUsable: true,
        store: 'other',
        namespace: 'tenant/books',
      ),
      const PbsGroupRows(
        items: [group],
        countScopeUsable: true,
        store: 'vault',
        namespace: 'other',
      ),
      const PbsRows(items: [group]),
    ]) {
      expect(
        PbsGroupCountSource.capture(
          rows,
          store: 'vault',
          namespace: 'tenant/books',
          group: group,
        ),
        isNull,
      );
    }
    expect(
      PbsGroupCountSource.capture(
        const PbsGroupRows(
          items: [group],
          countScopeUsable: true,
          store: 'vault',
          namespace: '/tenant',
        ),
        store: 'vault',
        namespace: '/tenant',
        group: group,
      ),
      isNull,
    );
  });

  test(
    'snapshot counts fail closed for partial, disputed, invalid or over-wide child results',
    () {
      final source = capture(const PbsRows(items: [group]))!;
      final p = point(DateTime.utc(2026, 12));
      for (final invalid in [
        PbsSnapshotRows(items: [p], truncated: true),
        PbsSnapshotRows(items: [p], malformed: 1),
        PbsSnapshotRows(items: [p], disputedEpochMicros: {0}),
        PbsSnapshotRows(items: [p, p]),
        PbsSnapshotRows(items: [point(p.time.toLocal())]),
        PbsSnapshotRows(
          items: [point(p.time.add(const Duration(microseconds: 1)))],
        ),
        PbsSnapshotRows(items: [point(DateTime.utc(1969))]),
        PbsSnapshotRows(
          items: List.generate(
            pbsMaxVisibleRows + 1,
            (i) => point(p.time.add(Duration(seconds: i))),
          ),
        ),
      ]) {
        expect(compare(source, invalid), isNull);
      }
    },
  );
}
