import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_list_filter.dart';
import 'package:virthelm/core/models.dart';

void main() {
  const guests = <Guest>[
    Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
      cpu: 0.35,
      mem: 1024,
      tags: ['prod', 'web'],
      pool: 'customer-a',
    ),
    Guest(
      node: 'pve1',
      vmid: 102,
      kind: 'lxc',
      name: 'cache',
      status: 'stopped',
      tags: ['dev'],
      pool: 'customer-a',
    ),
    Guest(
      node: 'pve2',
      vmid: 99,
      kind: 'qemu',
      name: 'web',
      status: 'running',
      cpu: 0.8,
      mem: 2048,
      tags: ['prod', 'db'],
      pool: 'customer-b',
    ),
    Guest(
      node: 'pve2',
      vmid: 101,
      kind: 'lxc',
      name: 'Web',
      status: 'unknown',
      mem: 4096,
    ),
    Guest(
      node: 'pve1',
      vmid: 104,
      kind: 'qemu',
      name: 'Backup',
      status: 'running',
      cpu: -1,
      mem: -1,
    ),
  ];

  bool favorite(Guest guest) => guest.kind == 'qemu' && guest.vmid == 101;
  String identity(Guest guest) => '${guest.kind}/${guest.node}/${guest.vmid}';

  test('default highlights favorites and breaks duplicate-name ties', () {
    final result = GuestListIndex(guests, isFavorite: favorite).visible();
    expect(result.first, same(guests.first));
    expect(result.skip(1).map(identity).toList(), [
      'qemu/pve1/104',
      'lxc/pve1/102',
      'qemu/pve2/99',
      'lxc/pve2/101',
    ]);
    expect(guests.first, same(result.first));
  });

  test('search is trimmed, case-insensitive and includes node and VMID', () {
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(search: ' WEB ').length,
      3,
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(search: 'pve2').length,
      2,
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(search: '101').length,
      2,
    );
  });

  test('search plus tag and pool filters compose from inventory metadata', () {
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(search: 'customer-b').map(identity),
      ['qemu/pve2/99'],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(search: 'DB').map(identity),
      ['qemu/pve2/99'],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(tag: 'prod').map(identity),
      ['qemu/pve1/101', 'qemu/pve2/99'],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(tag: 'prod', pool: 'customer-b').map(identity),
      ['qemu/pve2/99'],
    );
    expect(
      GuestListIndex(guests, isFavorite: favorite).visible(tag: 'Prod'),
      isEmpty,
      reason: 'tag identity remains case-sensitive',
    );
  });

  test('kind, node and status filters compose without changing writes', () {
    final result = GuestListIndex(
      guests,
      isFavorite: favorite,
    ).visible(kind: GuestKindFilter.qemu, node: 'pve2', status: 'running');
    expect(result.map(identity), ['qemu/pve2/99']);
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(kind: GuestKindFilter.lxc, status: 'stopped').map(identity),
      ['lxc/pve1/102'],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(status: 'favorites').map(identity),
      ['qemu/pve1/101'],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(status: 'stopped').length,
      1,
    );
    expect(
      GuestListIndex(guests, isFavorite: favorite).visible(node: 'not-visible'),
      isEmpty,
    );
  });

  test('template filter is distinct from stopped workloads', () {
    const template = Guest(
      node: 'pve3',
      vmid: 900,
      kind: 'qemu',
      name: 'Ubuntu template',
      status: 'stopped',
      isTemplate: true,
    );
    final inventory = [...guests, template];

    expect(
      GuestListIndex(
        inventory,
        isFavorite: favorite,
      ).visible(status: 'templates').map(identity),
      ['qemu/pve3/900'],
    );
    expect(
      GuestListIndex(
        inventory,
        isFavorite: favorite,
      ).visible(status: 'stopped').map(identity),
      ['lxc/pve1/102'],
    );
    expect(
      GuestListIndex(inventory, isFavorite: favorite).visible(status: 'all'),
      hasLength(6),
    );
  });

  test('numeric VMID and metric sorts are stable with absent telemetry', () {
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(sort: GuestSort.vmid).map(identity),
      [
        'qemu/pve2/99',
        'lxc/pve2/101',
        'qemu/pve1/101',
        'lxc/pve1/102',
        'qemu/pve1/104',
      ],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(sort: GuestSort.cpu).map(identity),
      [
        'qemu/pve2/99',
        'qemu/pve1/101',
        'qemu/pve1/104',
        'lxc/pve1/102',
        'lxc/pve2/101',
      ],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(sort: GuestSort.memory).map(identity),
      [
        'lxc/pve2/101',
        'qemu/pve2/99',
        'qemu/pve1/101',
        'qemu/pve1/104',
        'lxc/pve1/102',
      ],
    );
    expect(
      GuestListIndex(
        guests,
        isFavorite: favorite,
      ).visible(sort: GuestSort.name).map(identity).first,
      'qemu/pve1/104',
    );
  });
  test('large inventory reads favorites once and reuses unchanged results', () {
    final guests = [
      for (var i = 0; i < 5000; i++)
        Guest(
          node: 'node-${i % 8}',
          vmid: 100 + i,
          kind: i.isEven ? 'qemu' : 'lxc',
          name: 'Workload-${i.toString().padLeft(4, '0')}',
          status: i.isEven ? 'running' : 'stopped',
          tags: ['team-${i % 32}'],
          pool: i.isEven ? 'Shared' : 'shared',
          cpu: i / 5000,
        ),
    ];
    var lookups = 0;
    final index = GuestListIndex(
      guests,
      isFavorite: (guest) {
        lookups++;
        return guest.vmid == 5099;
      },
    );
    expect(index.nodes, hasLength(8));
    expect(index.tags, hasLength(32));
    expect(index.pools, ['Shared', 'shared']);
    expect(index.visible().first.vmid, 5099);
    final matches = index.visible(search: ' WORKLOAD-049 ');
    expect(matches, hasLength(10));
    expect(identical(matches, index.visible(search: 'workload-049')), isTrue);
    expect(() => matches.clear(), throwsUnsupportedError);
    expect(
      index
          .visible(search: 'workload', tag: 'team-3', sort: GuestSort.cpu)
          .first
          .name,
      'Workload-4995',
    );
    expect(index.visible(status: 'favorites').single.vmid, 5099);
    expect(index.visible(pool: 'Shared', kind: GuestKindFilter.lxc), isEmpty);
    // A typing burst and unrelated rebuilds never call back into the controller.
    for (final search in ['w', 'wo', 'wor', 'work', 'workload-4', '']) {
      index.visible(search: search);
    }
    expect(lookups, guests.length);
  });
}
