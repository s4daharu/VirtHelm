import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_power_review_queue.dart';
import 'package:virthelm/core/models.dart';

Guest _guest(int id, {String node = 'fixture', bool template = false}) => Guest(
  node: node,
  vmid: id,
  kind: 'qemu',
  name: 'Fixture $id',
  status: 'stopped',
  isTemplate: template,
);

Inventory _snapshot(List<Guest> guests) => Inventory(
  nodes: const [Node(name: 'fixture', status: 'online')],
  guests: guests,
  fetchedAt: DateTime.utc(2026, 12, 17),
);

void main() {
  test(
    'guided queue freezes exact selections in operator order and stays bounded',
    () {
      final guests = [for (var id = 100; id < 111; id++) _guest(id)];
      final snapshot = _snapshot(guests);
      for (final invalid in [
        <Guest>[],
        guests,
        [guests.first, guests.first],
        [_guest(guests.first.vmid)],
        [guests.last, _guest(999)],
      ]) {
        expect(
          GuestPowerReviewQueue.start(snapshot, GuestAction.start, invalid),
          isNull,
        );
      }
      final wanted = [guests.last, guests.first];
      final queue = GuestPowerReviewQueue.start(
        snapshot,
        GuestAction.start,
        wanted,
      )!;
      wanted.clear();
      expect(queue.targets, [guests.last, guests.first]);
      expect(queue.current, same(guests.last));
      expect(queue.targets.clear, throwsUnsupportedError);
      final disputed = _snapshot([guests.first, _guest(100, node: 'other')]);
      expect(
        GuestPowerReviewQueue.start(disputed, GuestAction.start, [
          guests.first,
        ]),
        isNull,
      );

      for (final guest in [
        _guest(100, node: 'localhost'),
        _guest(100, template: true),
      ]) {
        expect(
          GuestPowerReviewQueue.start(_snapshot([guest]), GuestAction.start, [
            guest,
          ]),
          isNull,
        );
      }
    },
  );

  test('guided queue decisions cannot cross rows or fresh snapshots', () {
    final first = _guest(100);
    final second = _guest(101);
    final snapshot = _snapshot([first, second]);
    final queue = GuestPowerReviewQueue.start(snapshot, GuestAction.start, [
      first,
      second,
    ])!;
    GuestPowerReviewQueue? review(Guest guest, Inventory current) =>
        queue.record(
          currentSnapshot: current,
          guest: guest,
          finding: GuestPowerReviewFinding.reportedMatch,
          decision: GuestPowerReviewDecision.reviewed,
        );
    expect(review(second, snapshot), isNull);
    expect(review(first, _snapshot([first, second])), isNull);
    final noted = review(first, snapshot)!;
    expect(noted.current, same(second));
    expect(noted.reviewed, 1);
    expect(queue.reviewed, 0);
    expect(
      noted.record(
        currentSnapshot: snapshot,
        guest: first,
        finding: GuestPowerReviewFinding.reportedMatch,
        decision: GuestPowerReviewDecision.reviewed,
      ),
      isNull,
    );
  });

  test(
    'guided queue cannot mark an unknown row reviewed or silently skip it',
    () {
      final guest = _guest(100);
      final snapshot = _snapshot([guest]);
      final queue = GuestPowerReviewQueue.start(snapshot, GuestAction.start, [
        guest,
      ])!;
      GuestPowerReviewQueue? submit(
        GuestPowerReviewFinding finding,
        GuestPowerReviewDecision decision,
      ) => queue.record(
        currentSnapshot: snapshot,
        guest: guest,
        finding: finding,
        decision: decision,
      );
      expect(
        submit(
          GuestPowerReviewFinding.readDenied,
          GuestPowerReviewDecision.reviewed,
        ),
        isNull,
      );
      expect(
        submit(
          GuestPowerReviewFinding.unresolvedOperation,
          GuestPowerReviewDecision.reviewed,
        ),
        isNull,
      );
      expect(
        submit(
          GuestPowerReviewFinding.expired,
          GuestPowerReviewDecision.deferred,
        ),
        isNull,
      );
      expect(queue.current, same(guest));
      final deferred = submit(
        GuestPowerReviewFinding.unknownState,
        GuestPowerReviewDecision.deferred,
      )!;
      expect(deferred.current, isNull);
      expect(deferred.reviewed, 0);
      expect(deferred.deferred, 1);
    },
  );
}
