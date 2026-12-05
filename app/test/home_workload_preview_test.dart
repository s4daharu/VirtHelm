import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_inventory.dart';
import 'package:virthelm/ui/home_workload_preview.dart';

void main() {
  test(
    '5000 entries retain at most three workloads and count without templates',
    () {
      final guests = List.generate(
        5000,
        (i) => Guest(
          node: 'fixture',
          vmid: i + 100,
          kind: 'qemu',
          name: 'Fixture $i',
          status: i.isEven ? 'running' : 'stopped',
          isTemplate: i % 5 == 0,
        ),
      );
      final summary = summarizeHomeGuests(
        guests,
        isFavorite: (guest) => guest.vmid == 105 || guest.vmid >= 5098,
      );
      expect(
        (summary.count, summary.running, summary.stopped),
        (4000, 2000, 2000),
      );
      expect(summary.rows.map((guest) => guest.vmid), [5098, 5099, 101]);
    },
  );

  test('cached template-only inventory reports zero workloads', () {
    final result = summarizeCachedHomeGuests(const [
      OfflineInventoryGuest(
        node: 'fixture',
        vmid: 100,
        kind: 'qemu',
        name: 'Template',
        status: 'stopped',
        isTemplate: true,
      ),
    ]);
    expect(result.count, 0);
    expect(result.rows, isEmpty);
  });
}
