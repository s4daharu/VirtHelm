import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_console_checks.dart';
import 'package:virthelm/core/models.dart';

void main() {
  test('exact-path console hints distinguish missing, denied and granted', () {
    const guest = Guest(
      node: 'lab-1',
      vmid: 120,
      kind: 'lxc',
      status: 'running',
      name: 'fixture',
    );
    expect(isReviewedConsoleGuest(guest, '8.4.10'), isTrue);
    bool? hint(Map<String, dynamic>? permissions) =>
        consolePermission(guest, permissions);
    expect(hint(null), isNull);
    expect(
      hint({
        '/vms/121': {'VM.Console': 1},
      }),
      isNull,
    );
    expect(
      hint({
        '/vms/120': {'VM.Console': null},
      }),
      isNull,
    );
    expect(
      hint({
        '/vms/120': {'VM.Audit': 1},
      }),
      isFalse,
    );
    expect(
      hint({
        '/vms/120': {'VM.Console': 0},
      }),
      isTrue,
    );
  });
}
