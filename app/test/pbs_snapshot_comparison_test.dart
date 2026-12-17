import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_snapshot_comparison.dart';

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
