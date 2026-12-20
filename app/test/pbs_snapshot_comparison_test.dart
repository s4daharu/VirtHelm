import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_snapshot_comparison.dart';
import 'package:virthelm/core/pbs_snapshot_contents.dart';

PbsSnapshot _point(int seconds, {bool? protection, int? size}) => (
  time: DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
  protected: protection,
  verification: PbsVerification.notReported,
  reportedSizeBytes: size,
);

int _key(PbsSnapshot item) => item.time.microsecondsSinceEpoch;

void main() {
  test(
    'the exact two loaded unique points are ordered independently of selection order',
    () {
      final earlier = _point(10);
      final later = _point(100, protection: false, size: 0);
      final window = PbsSnapshotPairWindow(
        PbsSnapshotRows(items: [later, earlier], truncated: true),
      );
      expect(window.comparableCount, 2);
      expect(window.compare({_key(later)}), isNull);
      final pair = window.compare({_key(later), _key(earlier)})!;
      expect(pair.earlier, earlier);
      expect(pair.later, later);
      expect(pair.later.protected, isFalse);
      expect(pair.earlier.protected, isNull);
      expect(pair.later.reportedSizeBytes, 0);
      expect(pair.gap, const Duration(seconds: 90));
    },
  );

  group('reported entry composition', () {
    final early = _point(10), late = _point(45), stray = _point(80);
    final empty = PbsSnapshotContents.fromReported([]);
    final mixed = PbsSnapshotContents.fromReported([
      {'filename': 'private-name.fidx', 'size': -2},
      {'filename': 'second.fidx'},
      {'filename': 'catalog.didx'},
      {'filename': 'index.json.blob'},
      {'filename': 'metadata.blob'},
      {'filename': 'opaque.name'},
    ]);
    PbsSnapshotRows rows(
      Map<int, PbsSnapshotContents> contents, {
      bool partial = false,
      int malformed = 0,
      Set<int> disputed = const {},
      List<PbsSnapshot>? points,
    }) => PbsSnapshotRows(
      items: points ?? [late, early],
      reportedContents: contents,
      truncated: partial,
      malformed: malformed,
      disputedEpochMicros: disputed,
    );
    PbsSnapshotPair? pair(PbsSnapshotRows source) =>
        PbsSnapshotPairWindow(source).compare({_key(late), _key(early)});

    test(
      'pair uses selected epochs, immutable receipt and literal suffix counts',
      () {
        final data = {_key(late): mixed, _key(early): empty};
        final window = PbsSnapshotPairWindow(rows(data));
        data[_key(late)] = empty;
        final entries = window.compare({_key(late), _key(early)})!.entries!;
        expect(entries.earlier, PbsEntryListState.empty);
        expect(entries.later, PbsEntryListState.reported);
        expect(entries.byKind, {
          PbsContentKind.fixedIndex: (earlier: 0, later: 2),
          PbsContentKind.dynamicIndex: (earlier: 0, later: 1),
          PbsContentKind.blob: (earlier: 0, later: 1),
          PbsContentKind.manifest: (earlier: 0, later: 1),
          PbsContentKind.other: (earlier: 0, later: 1),
        });
        final bothEmpty = pair(
          rows({_key(early): empty, _key(late): empty}),
        )!.entries!;
        expect(bothEmpty.byKind!.values, everyElement((earlier: 0, later: 0)));
      },
    );

    test(
      'missing, invalid, over-limit and omission never produce paired counts',
      () {
        final boundary = [
          for (var i = 0; i < 128; i++) {'filename': 'index-$i.didx'},
        ];
        final atLimit = pair(
          rows({
            _key(early): empty,
            _key(late): PbsSnapshotContents.fromReported(boundary),
          }),
        )!.entries!;
        expect(atLimit.byKind![PbsContentKind.dynamicIndex], (
          earlier: 0,
          later: 128,
        ));
        for (final (input, state)
            in <(PbsSnapshotContents?, PbsEntryListState)>[
              (null, PbsEntryListState.notReported),
              (PbsSnapshotContents.notReported, PbsEntryListState.notReported),
              (
                PbsSnapshotContents.fromReported(null),
                PbsEntryListState.unrecognized,
              ),
              (
                PbsSnapshotContents.fromReported({}),
                PbsEntryListState.unrecognized,
              ),
              (
                PbsSnapshotContents.fromReported([...boundary, null]),
                PbsEntryListState.tooMany,
              ),
              (
                PbsSnapshotContents.fromReported([
                  null,
                  {'filename': 'ok.fidx'},
                ]),
                PbsEntryListState.omitted,
              ),
              (
                PbsSnapshotContents.fromReported([
                  {'filename': 'repeat'},
                  {'filename': 'repeat'},
                ]),
                PbsEntryListState.omitted,
              ),
            ]) {
          final result = pair(
            rows({_key(early): empty, _key(late): ?input}),
          )!.entries!;
          expect(result.earlier, PbsEntryListState.empty);
          expect(result.later, state);
          expect(result.byKind, isNull);
          final reverse = pair(
            rows({_key(late): mixed, _key(early): ?input}),
          )!.entries!;
          expect(reverse.earlier, state);
          expect(reverse.byKind, isNull);
        }
      },
    );

    test('incomplete or inconsistent receipts withhold only composition', () {
      final valid = {_key(late): mixed, _key(early): empty};
      for (final invalid in [
        rows(valid, partial: true),
        rows(valid, malformed: 1),
        rows(valid, disputed: {_key(stray)}, points: [late, early, stray]),
        rows(valid, points: [early, late, stray, stray]),
        rows({...valid, _key(stray): mixed}),
        rows({for (var i = 0; i <= pbsMaxVisibleRows; i++) i: mixed, ...valid}),
      ]) {
        expect(pair(invalid), isNotNull);
        expect(pair(invalid)!.entries, isNull);
      }
      expect(pair(rows(valid, disputed: {_key(late)})), isNull);
    });
  });

  test('disputed or duplicated epochs never become selected identities', () {
    final first = _point(1);
    final second = _point(2);
    final third = _point(3);
    final fourth = _point(4);
    final sameSecond = (
      time: second.time.toLocal(),
      protected: true,
      verification: PbsVerification.passed,
      reportedSizeBytes: 5376,
    );
    final window = PbsSnapshotPairWindow(
      PbsSnapshotRows(
        items: [first, second, third, fourth, sameSecond],
        disputedEpochMicros: {_key(first)},
        malformed: 2,
      ),
    );
    expect(window.comparableCount, 2);
    expect(window.canSelect(_key(first)), isFalse);
    expect(window.canSelect(_key(second)), isFalse);
    expect(window.compare({_key(first), _key(third)}), isNull);
    expect(window.compare({_key(third), _key(fourth)}), isNotNull);
  });

  test(
    'a different list or impossible timestamp cannot extend the comparison',
    () {
      final first = _point(1);
      final second = _point(2);
      final invented = _point(3);
      final beforeEpoch = _point(-1);
      final rows = [first, second, beforeEpoch];
      final window = PbsSnapshotPairWindow(PbsSnapshotRows(items: rows));
      rows[0] = invented;
      expect(window.canSelect(_key(beforeEpoch)), isFalse);
      expect(window.canSelect(_key(invented)), isFalse);
      expect(window.compare({_key(first), _key(second)}), isNotNull);
      expect(
        window.compare({_key(first), _key(second), _key(invented)}),
        isNull,
      );
    },
  );
}
