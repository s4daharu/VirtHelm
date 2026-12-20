import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';

void main() {
  GuestConfiguration config(String kind, Map<String, dynamic> input) =>
      GuestConfiguration.fromApi(input, kind: kind);
  test('reads each raw backing property into slot/pool only', () {
    final q = config('qemu', {
      'scsi0': 'file=local-lvm:vm-101-disk-1,size=8G',
      'virtio1': 'local-lvm:vm-202-disk-2',
      'ide2': 'none,media=cdrom',
      'unused0': 'old:vm-101-disk-5',
      'args': 'private',
    }).storageReferences!;
    expect(q.slots.map((e) => (e.slot, e.pool)), [
      ('scsi0', 'local-lvm'),
      ('virtio1', 'local-lvm'),
    ]);
    final l = config('lxc', {
      'rootfs': 'local:subvol-101-disk-0,size=8G',
      'mp0': 'volume=data:subvol-101-disk-1,mp=/private/target',
      'mp1': '/host/private,mp=/private/bind',
    }).storageReferences!;
    expect(l.slots.map((e) => (e.slot, e.pool)), [
      ('mp0', 'data'),
      ('rootfs', 'local'),
    ]);
  });
  test(
    'rejects loss, collisions, unknown or mixed syntax without affecting legacy fields',
    () {
      const valid = 'data:vm-101-disk-0';
      for (final extra in <Map<String, dynamic>>[
        {'SCSI0': valid},
        {'scsi00': valid},
        {'scsi31': valid},
        {' scsi1': valid},
        {'scsi1': 'da\u0000ta:vm-101-disk-2'},
        {'scsi1': valid},
        {'scsi1': 'DATA:vm-101-disk-1'},
        {'scsi1': 'Data:vm-101-disk-2,unknown=on'},
        {'scsi1': 'data:12'},
        {'scsi1': 'data:vm-101-disk-1,volume=$valid'},
        {'scsi1': 'data:vm-101-disk-1,media=disk,media=cdrom'},
        {'scsi1': 12},
        {'rootfs': 'data:subvol-101-disk-1'},
        {'scsi1': 'data:vm-101-disk-1,size=${'1' * 300}G'},
      ]) {
        final c = config('qemu', {'scsi0': valid, ...extra});
        expect(c.storageReferences, isNull, reason: extra.keys.join(','));
        expect(c.storage, isNotEmpty);
      }
      expect(
        config('lxc', {'mp0': 'data:subvol-101-disk-0'}).storageReferences,
        isNull,
      );
      expect(
        config('qemu', {'ide2': 'none,media=cdrom'}).storageReferences,
        isNull,
      );
    },
  );
  test(
    'reviewed pool grammar, common disk properties and colliding mounts',
    () {
      for (final pool in ['a', 'data-', 'data_', 'data.']) {
        expect(
          config('qemu', {'scsi0': '$pool:vm-101-disk-0'}).storageReferences,
          isNull,
        );
      }
      expect(
        config('qemu', {
          'scsi0': 'data:vm-101-disk-0,size=8G,discard=on,iothread=1',
        }).storageReferences?.slots.single.pool,
        'data',
      );
      expect(
        config('qemu', {
          'ide0': 'data:vm-101-disk-0,iothread=1',
        }).storageReferences,
        isNull,
      );
      expect(
        config('lxc', {
          'mp0': 'data:subvol-101-disk-1,mp=/data',
          'mp1': '/bind/source,mp=/data',
        }).storageReferences,
        isNull,
      );
    },
  );
}
