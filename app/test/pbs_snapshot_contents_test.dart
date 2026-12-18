import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_snapshot_contents.dart';

void main() {
  test('missing, malformed, empty and oversized lists remain distinct', () {
    expect(
      PbsSnapshotContents.fromReported(null, present: false).state,
      PbsContentsState.notReported,
    );
    for (final bad in [null, '[]', {}, 1]) {
      expect(
        PbsSnapshotContents.fromReported(bad).state,
        PbsContentsState.unrecognized,
      );
    }
    expect(
      PbsSnapshotContents.fromReported([]).state,
      PbsContentsState.reported,
    );
    expect(PbsSnapshotContents.fromReported([]).recognized, 0);
    expect(
      PbsSnapshotContents.fromReported(
        List.filled(129, {'filename': 'x.fidx'}),
      ).state,
      PbsContentsState.tooMany,
    );
  });
  test(
    'counts safe unique names by type only; duplicate and malformed rows count as omitted',
    () {
      final result = PbsSnapshotContents.fromReported([
        {'filename': 'private.img.fidx', 'size': 3, 'crypt-mode': 'SECRET'},
        {'filename': 'home.pxar.didx', 'size': 0},
        {'filename': 'qemu-server.conf.blob', 'size': 1.5},
        {'filename': 'index.json.blob', 'size': 9007199254740991},
        {'filename': 'other.abc', 'size': 9007199254740992},
        {'filename': 'duplicate.blob', 'size': 88},
        {'filename': 'duplicate.blob', 'size': 99},
        {'filename': '../private.pxar.didx'},
        {'filename': 'bad\u202e.blob'},
        {'filename': 'bad\n.blob'},
        {'filename': 'C:\\a.blob'},
        {'filename': '.hidden'},
        {'filename': 'a' * 256},
        null,
      ]);
      expect(result.counts, {
        PbsContentKind.fixedIndex: 1,
        PbsContentKind.dynamicIndex: 1,
        PbsContentKind.blob: 1,
        PbsContentKind.manifest: 1,
        PbsContentKind.other: 1,
      });
      expect(result.withSize, 3);
      expect(result.omitted, 9);
      expect(result.recognized, 5);
      expect(() => result.counts.clear(), throwsUnsupportedError);
    },
  );
}
