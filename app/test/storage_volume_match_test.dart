import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/storage_content.dart';
import 'package:virthelm/core/storage_volume_match.dart';

void main() {
  final at = DateTime.utc(2026, 12, 20, 8);
  Inventory inventory(List<dynamic> rows) => Inventory.fromResources([
    {'type': 'node', 'node': 'alpha', 'status': 'online'},
    {'type': 'node', 'node': 'beta', 'status': 'online'},
    {'type': 'qemu', 'node': 'alpha', 'vmid': 101},
    {'type': 'qemu', 'node': 'beta', 'vmid': 102, 'template': 1},
    {'type': 'lxc', 'node': 'alpha', 'vmid': 103},
    ...rows,
  ], fetchedAt: at);
  StorageContent content(
    List<Object?> rows, {
    StorageContentKind kind = StorageContentKind.vm,
  }) => StorageContent.fromRows(rows, storage: 'store', kind: kind);
  StorageVolumeMatch? match(
    StorageContent c, {
    Inventory? i,
    StorageContentKind kind = StorageContentKind.vm,
    DateTime? received,
  }) => StorageVolumeMatch.evaluate(
    volumeList: c,
    inventory: i ?? inventory([]),
    kind: kind,
    storage: 'store',
    node: 'alpha',
    volumeReadAt: received ?? at.add(const Duration(seconds: 1)),
  );

  test(
    'guest kind and ID match only the reported ID, not the name or location',
    () {
      final r = match(
        content([
          {'volid': 'store:vm-101-disk-0'},
          {'volid': 'store:vm-101-disk-1', 'vmid': 101},
          {'volid': 'store:vm-102-disk-1', 'vmid': 102},
          {'volid': 'store:vm-103-disk-1', 'vmid': 103},
          {'volid': 'store:vm-104-disk-1', 'vmid': 104},
        ]),
      )!;
      expect(r.inventoryAt, at);
      expect(r.volumeReadAt, at.add(const Duration(seconds: 1)));
      expect(r.rows.map((v) => v.state), [
        VolumeMatchState.noReportedId,
        VolumeMatchState.matched,
        VolumeMatchState.matched,
        VolumeMatchState.differentKind,
        VolumeMatchState.notVisible,
      ]);
      expect(r.rows.map((v) => v.node), [null, 'alpha', 'beta', null, null]);
      expect(r.rows[2].template, isTrue);
    },
  );
  test(
    'hold partial, mismatched-kind, wrong-inventory, and ambiguous evidence',
    () {
      final v = {'volid': 'store:vm-101-disk-0', 'vmid': 101};
      expect(match(content([])), isNull);
      expect(match(content([v, null])), isNull);
      expect(match(content([v, v])), isNull);
      expect(
        match(
          content([
            v,
            {'volid': 'store:101/vm-101-disk-0', 'vmid': 1},
          ]),
        ),
        isNull,
      );
      expect(match(content([v]), kind: StorageContentKind.container), isNull);
      expect(
        match(content([v]), received: at.subtract(const Duration(seconds: 1))),
        isNull,
      );
      expect(
        match(
          content([v]),
          i: inventory([
            {'type': 'node', 'node': 'ALPHA', 'status': 'online'},
          ]),
        ),
        isNull,
      );
      expect(
        match(
          content([v]),
          i: inventory([
            {'type': 'node', 'node': 'al\u200bpha', 'status': 'online'},
          ]),
        ),
        isNull,
      );
      expect(
        match(
          content([v]),
          i: inventory([
            {'type': 'lxc', 'node': 'beta', 'vmid': 101},
          ]),
        ),
        isNull,
      );
      expect(
        match(
          content([v]),
          i: inventory([
            {'type': 'qemu', 'node': 'missing', 'vmid': 104},
          ]),
        ),
        isNull,
      );
    },
  );
  test(
    'one malformed explicitly reported ID withholds the review but not legacy rows',
    () {
      final mixed = content([
        {'volid': 'store:vm-101-disk-0', 'vmid': 101},
        {'volid': 'store:vm-102-disk-0', 'vmid': 102.0},
      ]);
      expect(mixed.entries.length, 2);
      expect(mixed.partial, isFalse);
      expect(match(mixed), isNull);
    },
  );
}
