import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_snapshot_contents.dart';

void main() {
  test(
    'projects only recognized modes for distinct reviewed archive entries',
    () {
      final contents = PbsSnapshotContents.fromReported([
        {'filename': 'VIRTUAL-ONE.fidx', 'size': 0, 'crypt-mode': 'encrypt'},
        {'filename': 'VIRTUAL-TWO.didx', 'size': 0, 'crypt-mode': 'none'},
        {
          'filename': 'VIRTUAL-THREE.blob',
          'size': 0,
          'crypt-mode': 'sign-only',
        },
        {'filename': 'VIRTUAL-FOUR.blob', 'size': 0},
        {'filename': 'VIRTUAL-FIVE.fidx', 'size': 0, 'crypt-mode': null},
        {'filename': 'VIRTUAL-SIX.fidx', 'size': 0, 'crypt-mode': 'UNREVIEWED'},
        {'filename': 'VIRTUAL-SEVEN.fidx', 'size': 0, 'crypt-mode': true},
        {'filename': 'index.json.blob', 'size': 0, 'crypt-mode': 'sign-only'},
        {
          'filename': 'directory/hidden.fidx',
          'size': 0,
          'crypt-mode': 'encrypt',
        },
        {'filename': 'directory', 'size': 0, 'crypt-mode': 'encrypt'},
        {'filename': 'duplicate.blob', 'size': 0, 'crypt-mode': 'encrypt'},
        {'filename': 'duplicate.blob', 'size': 0, 'crypt-mode': 'none'},
        {'filename': 'unsized.fidx', 'crypt-mode': 'encrypt'},
        {'filename': 'bad-size.fidx', 'size': 0.0, 'crypt-mode': 'encrypt'},
        {
          'filename': 'huge-size.fidx',
          'size': 9007199254740992,
          'crypt-mode': 'encrypt',
        },
      ]);
      expect(contents.cryptModes, {
        PbsCryptMode.encrypted: 1,
        PbsCryptMode.neither: 1,
        PbsCryptMode.signedOnly: 1,
        PbsCryptMode.notReported: 1,
        PbsCryptMode.unrecognized: 3,
        PbsCryptMode.noUsableSize: 3,
      });
      expect(contents.hasReportedEncryption, isTrue);
      expect(contents.encryptionUncertain, isTrue);
      expect(() => contents.cryptModes.clear(), throwsUnsupportedError);
    },
  );

  test(
    'overflow, fallback rows and the synthesized manifest cannot prove a mode',
    () {
      for (final contents in [
        PbsSnapshotContents.fromReported(null, present: false),
        PbsSnapshotContents.fromReported(null),
        PbsSnapshotContents.fromReported([]),
        PbsSnapshotContents.fromReported(
          List.generate(
            129,
            (i) => {'filename': '$i.fidx', 'crypt-mode': 'encrypt'},
          ),
        ),
        PbsSnapshotContents.fromReported([
          {'filename': 'index.json.blob', 'size': 0, 'crypt-mode': 'encrypt'},
        ]),
      ]) {
        expect(contents.encryptionUncertain, isTrue);
        expect(contents.hasReportedEncryption, isFalse);
        expect(contents.cryptModes, isEmpty);
      }
      final fallback = PbsSnapshotContents.fromReported([
        {'filename': 'one.fidx'},
        {'filename': 'one.didx'},
      ]);
      expect(fallback.cryptModes, {PbsCryptMode.noUsableSize: 2});
      expect(fallback.encryptionUncertain, isTrue);
      final reported = PbsSnapshotContents.fromReported([
        {'filename': 'report.blob', 'size': 0, 'crypt-mode': 'none'},
      ]);
      expect(reported.encryptionUncertain, isFalse);
      expect(reported.hasReportedEncryption, isFalse);
      expect(reported.cryptModes, {PbsCryptMode.neither: 1});
    },
  );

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
