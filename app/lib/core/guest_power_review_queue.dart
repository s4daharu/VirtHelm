import 'models.dart';

enum GuestPowerReviewDecision { reviewed, deferred }

/// A local checklist. Decisions never represent a submission or task result.
final class GuestPowerReviewQueue {
  const GuestPowerReviewQueue._(
    this.snapshot,
    this.action,
    this.targets,
    this.decisions,
  );

  static const maxTargets = 10;

  final Inventory snapshot;
  final GuestAction action;
  final List<Guest> targets;
  final List<GuestPowerReviewDecision> decisions;

  int get position => decisions.length;
  Guest? get current => position < targets.length ? targets[position] : null;
  int get reviewed => decisions
      .where((choice) => choice == GuestPowerReviewDecision.reviewed)
      .length;
  int get deferred => position - reviewed;

  /// Reject the entire selection on ambiguity rather than silently dropping rows.
  static GuestPowerReviewQueue? start(
    Inventory snapshot,
    GuestAction action,
    Iterable<Guest> selection,
  ) {
    final targets = selection.take(maxTargets + 1).toList(growable: false);
    if (targets.isEmpty || targets.length > maxTargets) return null;
    final wanted = <int, Guest>{};
    for (final guest in targets) {
      if (guest.vmid < 100 ||
          guest.vmid > 999999999 ||
          wanted.containsKey(guest.vmid) ||
          guest.isTemplate ||
          (guest.kind != 'qemu' && guest.kind != 'lxc') ||
          !Node.isExactTargetName(guest.node)) {
        return null;
      }
      wanted[guest.vmid] = guest;
    }
    final confirmed = <int>{};
    for (final observed in snapshot.guests) {
      final expected = wanted[observed.vmid];
      if (expected == null) continue;
      if (!identical(observed, expected) || !confirmed.add(observed.vmid)) {
        return null;
      }
    }
    if (confirmed.length != targets.length) return null;
    return GuestPowerReviewQueue._(
      snapshot,
      action,
      List.unmodifiable(targets),
      const [],
    );
  }

  static bool canRecordReview(GuestPowerReviewFinding finding) =>
      finding == GuestPowerReviewFinding.reportedMatch ||
      finding == GuestPowerReviewFinding.checkedMatch;

  /// Returns a new queue only for an explicit decision on the exact current row.
  /// Expiry is not a reason to mark a row deferred. The old queue is discarded.
  GuestPowerReviewQueue? record({
    required Inventory currentSnapshot,
    required Guest guest,
    required GuestPowerReviewFinding finding,
    required GuestPowerReviewDecision decision,
  }) {
    if (!identical(currentSnapshot, snapshot) ||
        !identical(guest, current) ||
        finding == GuestPowerReviewFinding.expired ||
        (decision == GuestPowerReviewDecision.reviewed &&
            !canRecordReview(finding))) {
      return null;
    }
    return GuestPowerReviewQueue._(
      snapshot,
      action,
      targets,
      List.unmodifiable([...decisions, decision]),
    );
  }
}
