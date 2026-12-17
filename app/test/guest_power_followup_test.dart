import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/ui/guest_power_followup.dart';

Guest guest({
  int vmid = 101,
  String node = 'n1',
  String kind = 'qemu',
  bool template = false,
  String status = 'running',
}) => Guest(
  node: node,
  vmid: vmid,
  kind: kind,
  name: 'Unrelated display name',
  status: status,
  isTemplate: template,
);
Inventory inventory(List<Guest> guests, {int malformed = 0}) => Inventory(
  nodes: const [Node(name: 'n1', status: 'online')],
  guests: guests,
  fetchedAt: DateTime.utc(2026),
  malformedGuestRecords: malformed,
);

void main() {
  test('follow-up matches just one unambiguous non-template guest', () {
    final target = GuestPowerFollowupTarget.fromGuest(guest());
    final updated = guest(status: 'stopped');
    expect(
      target.resolve(inventory([updated, guest(vmid: 102)])),
      same(updated),
    );
    for (final snapshot in <Inventory?>[
      null,
      inventory([]),
      inventory([guest(vmid: 102)]),
      inventory([guest(node: 'other')]),
      inventory([guest(kind: 'lxc')]),
      inventory([guest(template: true)]),
      inventory([updated], malformed: 1),
      inventory([updated, guest()]),
      inventory([updated, guest(kind: 'lxc')]),
    ]) {
      expect(target.resolve(snapshot), isNull);
    }
  });
  test('a current node observation requires one exact online node', () {
    final target = GuestPowerFollowupTarget.fromGuest(guest());
    Inventory snapshot(List<Node> nodes) => Inventory(
      guests: [guest()],
      nodes: nodes,
      fetchedAt: DateTime.utc(2026),
    );
    const online = Node(name: 'n1', status: 'online');
    expect(target.hasOneOnlineNode(snapshot([online])), isTrue);
    for (final nodes in <List<Node>>[
      [],
      [online, online],
      [online, const Node(name: ' n1 ', status: 'offline')],
      [const Node(name: ' n1 ', status: 'online')],
      [const Node(name: 'other', status: 'online')],
      [const Node(name: 'n1', status: 'offline')],
    ]) {
      expect(target.hasOneOnlineNode(snapshot(nodes)), isFalse);
    }
    for (final bad in [
      guest(node: 'localhost'),
      guest(node: 'Unknown'),
      guest(kind: 'unknown'),
      guest(vmid: 0),
    ]) {
      expect(
        GuestPowerFollowupTarget.fromGuest(bad).resolve(snapshot([online])),
        isNull,
      );
      expect(
        GuestPowerFollowupTarget.fromGuest(bad).resolve(inventory([bad])),
        isNull,
      );
    }
  });
  testWidgets(
    'unconfirmed task and reported running guest are separate evidence',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GuestPowerFollowupPanel(
              action: GuestAction.start,
              worker: GuestPowerWorkerClue.unconfirmed,
              guest: guest(),
              inventoryCurrent: true,
            ),
          ),
        ),
      );
      expect(find.text('Start: outcome unconfirmed'), findsOneWidget);
      expect(
        find.textContaining('No task reference was confirmed'),
        findsOneWidget,
      );
      expect(find.textContaining('Inventory reports Running'), findsOneWidget);
      expect(
        find.textContaining('does not establish what caused it'),
        findsOneWidget,
      );
      expect(find.textContaining('Do not repeat'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is ButtonStyleButton || w is IconButton,
        ),
        findsNothing,
      );
    },
  );
  testWidgets(
    'task reference and stale or unrecognized guest state are not verdicts',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final current in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: GuestPowerFollowupPanel(
                    action: GuestAction.reboot,
                    worker: GuestPowerWorkerClue.referenceReturned,
                    guest: guest(
                      status: current ? 'token@SENSITIVE' : 'stopped',
                    ),
                    inventoryCurrent: current,
                  ),
                ),
              ),
            ),
          ),
        );
        expect(
          find.textContaining('A task reference was returned'),
          findsOneWidget,
        );
        expect(
          find.textContaining('No current running or stopped state'),
          findsOneWidget,
        );
        expect(find.textContaining('token@SENSITIVE'), findsNothing);
        expect(find.textContaining('Inventory reports Stopped'), findsNothing);
        expect(find.textContaining('Unrelated display name'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
