import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_list_filter.dart';
import 'package:virthelm/core/guest_saved_view.dart';
import 'package:virthelm/core/portable_guest_filter.dart';

void main() {
  test(
    'all and only portable options roundtrip without source identifiers',
    () {
      for (final status in ['all', 'running', 'stopped', 'templates']) {
        for (final kind in GuestKindFilter.values) {
          for (final sort in GuestSort.values.where(
            (s) => s != GuestSort.favorites,
          )) {
            final selected = SavedGuestView.create(
              name: 'customer secret',
              status: status,
              kind: kind,
              sort: sort,
            );
            final preset = PortableGuestFilter.fromView(selected)!;
            expect(
              preset.document,
              'virthelm:guest-filter:v1/$status/${kind.name}/${sort.name}',
            );
            final local = PortableGuestFilter.parse(
              preset.document,
            )!.localView('My new view');
            expect(
              [
                local.status,
                local.kind,
                local.sort,
                local.search,
                local.node,
                local.pool,
                local.tag,
              ],
              [status, kind, sort, '', null, null, null],
            );
            expect(local.id, isNot(selected.id));
            expect(local.name, 'My new view');
          }
        }
      }
    },
  );
  test('favorite, free text and every scope dimension refuse export', () {
    for (final view in [
      SavedGuestView.create(name: 'a'),
      SavedGuestView.create(
        name: 'a',
        status: 'favorites',
        sort: GuestSort.name,
      ),
      SavedGuestView.create(name: 'a', search: 'x', sort: GuestSort.name),
      SavedGuestView.create(name: 'a', node: 'x', sort: GuestSort.name),
      SavedGuestView.create(name: 'a', tag: 'x', sort: GuestSort.name),
      SavedGuestView.create(name: 'a', pool: 'x', sort: GuestSort.name),
    ]) {
      expect(PortableGuestFilter.fromView(view), isNull);
    }
  });
  test(
    'strict grammar rejects extra, unknown, oversized or lookalike data',
    () {
      const good = 'virthelm:guest-filter:v1/running/lxc/name';
      for (final value in [
        '',
        ' $good',
        '$good\n',
        '$good/search=x',
        '$good/name',
        good.replaceAll('v1', 'v2'),
        good.replaceAll('running', 'Running'),
        good.replaceAll('lxc', 'LXC'),
        good.replaceAll('running', 'favorites'),
        good.replaceAll('name', 'favorites'),
        good.replaceAll('name', 'nаme'),
        '{"version":1}',
        'x' * 50000,
      ]) {
        expect(PortableGuestFilter.parse(value), isNull);
      }
    },
  );
}
