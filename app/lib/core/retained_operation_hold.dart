import 'guest_power_outcomes.dart';
import 'guest_power_recovery_journal.dart' show PowerRecoveryScope;
import 'models.dart';

/// Inputs from a future, independently validated retained-installation catalog.
/// The enrollment tag belongs to the one elected profile lifetime, not its
/// current origin, credential edition or a guess at cluster identity.
typedef RetainedHoldLineage = ({String installation, String enrollment});
typedef RetainedOpaqueHold = ({String reservation, String targetBinding});

/// An authenticated view supplied by the storage port, never decoded here.
/// Version one is reserve-only: revision zero is the known enrolled empty
/// state; revision one has one opaque hold covering the entire mutation domain.
final class RetainedHoldImage {
  const RetainedHoldImage({
    required this.lineage,
    required this.revision,
    required this.digest,
    required this.hold,
  });

  final RetainedHoldLineage lineage;
  final int revision;
  final String digest;
  final RetainedOpaqueHold? hold;

  bool _matches(RetainedHoldImage other) =>
      lineage == other.lineage &&
      revision == other.revision &&
      digest == other.digest &&
      hold == other.hold;
}

sealed class RetainedHoldWrite {
  const RetainedHoldWrite();
}

final class RetainedHoldCommitted extends RetainedHoldWrite {
  const RetainedHoldCommitted(this.predecessor, this.successor);

  final RetainedHoldImage predecessor, successor;
}

enum RetainedHoldWriteFailure { notDispatched, uncertain }

final class RetainedHoldNotConfirmed extends RetainedHoldWrite {
  const RetainedHoldNotConfirmed(this.reason);

  final RetainedHoldWriteFailure reason;
}

/// Storage interface only. No shipping provider implements this interface.
abstract interface class RetainedHoldTransactions {
  /// Return a new independently authenticated observation of both retained
  /// members. Missing, partial, corruption, unknown state or lineage mismatch
  /// is null, never empty. A provider must not create, repair, or return its
  /// cached writer acknowledgement here.
  Future<RetainedHoldImage?> reopen();

  /// Verify the exact predecessor and consume [permit] inside the serialized
  /// storage slot immediately before the irreversible local write. A declined
  /// permit cannot advance the ledger. No queue, retry or network is provided
  /// here; the adapter must report unknown if durability is uncertain.
  Future<RetainedHoldWrite> compareAndReserve(
    RetainedHoldImage expected,
    RetainedOpaqueHold hold,
    RetainedReservationPermit permit,
  );
}

/// Called only by a future local storage adapter. The first attempt consumes
/// the capability even if the target was mismatched or its scope expired.
final class RetainedReservationPermit {
  RetainedReservationPermit._(this._expected, this._hold, this._current);

  final RetainedHoldImage _expected;
  final RetainedOpaqueHold _hold;
  bool Function()? _current;
  bool _claimed = false;

  bool consume(RetainedHoldImage expected, RetainedOpaqueHold hold) {
    final isCurrent = _current;
    _retire();
    if (isCurrent == null ||
        !_expected._matches(expected) ||
        _hold != hold ||
        !isCurrent()) {
      return false;
    }
    _claimed = true;
    return true;
  }

  void _retire() => _current = null;
}

/// Transient exact review supplied by a future trusted foreground owner.
/// [reservation] is an independent never-reused opaque nonce; [targetBinding]
/// is expected to authenticate the reviewed target, its exact saved
/// configuration and committed credential edition. No tagging key or remote
/// credential belongs here, and Guest data is never passed to the store.
final class RetainedPowerReview {
  const RetainedPowerReview({
    required this.lineage,
    required this.connection,
    required this.session,
    required this.credentialEdition,
    required this.foregroundReview,
    required this.guest,
    required this.action,
    required this.finding,
    required this.reservation,
    required this.targetBinding,
  });

  final RetainedHoldLineage lineage;
  final PowerRecoveryScope connection;
  final PowerBatchSession session;
  final int credentialEdition;
  final Object foregroundReview;
  final Guest guest;
  final GuestAction action;
  final GuestPowerReviewFinding finding;
  final String reservation, targetBinding;
}

/// 'ready' refers only to locally observed empty storage, not server authority.
enum RetainedHoldCondition { unavailable, ready, held }

enum RetainedInertResult { observed, unavailable, used }

/// No gateway, dispatcher or command permit. This result can only confirm that
/// the same opaque hold is independently observable once in the same review.
final class RetainedInertApproval {
  RetainedInertApproval._(this._confirm);

  Future<RetainedInertResult> Function()? _confirm;

  Future<RetainedInertResult> confirmObservation() async {
    final confirm = _confirm;
    if (confirm == null) return RetainedInertResult.used;
    _confirm = null;
    return confirm();
  }
}

/// Dormant reserve-first coordinator for one retained installation with one
/// enrolled mutation domain. Ordinary app routes must not construct this.
/// A restart may read an unresolved hold but cannot reissue an approval.
final class RetainedOperationHold {
  RetainedOperationHold({
    required RetainedHoldLineage enrollment,
    required String enrolledProfileId,
    required RetainedHoldTransactions store,
    required RetainedPowerReview? Function() currentReview,
  }) : this._(enrollment, enrolledProfileId, store, currentReview);

  RetainedOperationHold._(
    this._enrollment,
    this._profileId,
    this._store,
    this._currentReview,
  );

  final RetainedHoldLineage _enrollment;
  final String _profileId;
  final RetainedHoldTransactions _store;
  final RetainedPowerReview? Function() _currentReview;
  RetainedReservationPermit? _pendingPermit;
  bool _retired = false;
  bool _attempted = false;
  bool _reserving = false;

  static final _hex = RegExp(r'^[0-9a-f]{64}$');
  static final _zero = '0' * 64;

  static bool _opaque(String value) =>
      value.length == 64 && _hex.hasMatch(value) && value != _zero;

  bool get _validEnrollment =>
      _opaque(_enrollment.installation) &&
      _opaque(_enrollment.enrollment) &&
      _enrollment.installation != _enrollment.enrollment &&
      _profileId.isNotEmpty &&
      _profileId.length <= 128 &&
      _profileId.trim() == _profileId;

  bool _validHold(RetainedOpaqueHold hold) =>
      _opaque(hold.reservation) &&
      _opaque(hold.targetBinding) &&
      hold.reservation != hold.targetBinding;

  bool _validImage(RetainedHoldImage image) {
    if (image.lineage != _enrollment || !_opaque(image.digest)) return false;
    final hold = image.hold;
    return hold == null
        ? image.revision == 0
        : image.revision == 1 && _validHold(hold);
  }

  bool _matchesReview(RetainedPowerReview review) {
    // The owner must mint a new immutable review after any profile, route,
    // lock, authentication or foreground change, and retire the old owner
    // synchronously. Identical-looking contents are not a renewed review.
    if (_retired || !_validEnrollment) return false;
    final observedReview = _currentReview();
    if (_retired ||
        !identical(observedReview, review) ||
        review.lineage != _enrollment ||
        review.connection.profileId != _profileId ||
        review.session.profileId != _profileId ||
        review.session.generation < 0 ||
        !_opaque(review.connection.configurationId) ||
        review.credentialEdition <= 0 ||
        !_validHold((
          reservation: review.reservation,
          targetBinding: review.targetBinding,
        ))) {
      return false;
    }
    final evidence = PowerBatchOutcomes(
      session: review.session,
      action: review.action,
      review: {review.guest: review.finding},
    );
    return evidence.stage(review.guest) == PowerBatchStage.reviewed;
  }

  /// Thread-affine to the future foreground owner; no async gap in retirement.
  void retire() {
    _retired = true;
    _pendingPermit?._retire();
    _pendingPermit = null;
  }

  Future<RetainedHoldImage?> _freshObservation() async {
    final image = await _store.reopen();
    return image != null && _validImage(image) ? image : null;
  }

  Future<RetainedHoldCondition> inspect(RetainedPowerReview review) async {
    try {
      if (!_matchesReview(review)) return RetainedHoldCondition.unavailable;
      final image = await _freshObservation();
      if (image == null || !_matchesReview(review)) {
        return RetainedHoldCondition.unavailable;
      }
      if (image.hold != null) return RetainedHoldCondition.held;
      // An ambiguous attempted write must not turn into a new 'ready' this
      // owner, even if a later raw-looking observation appears empty.
      return _attempted
          ? RetainedHoldCondition.unavailable
          : RetainedHoldCondition.ready;
    } on Object {
      return RetainedHoldCondition.unavailable;
    }
  }

  Future<RetainedInertApproval?> reserve(RetainedPowerReview review) async {
    if (_retired || _attempted || _reserving) return null;
    // Claim entry before invoking the foreground owner: its synchronous
    // callback can reenter reserve before a valid review consumes the attempt.
    _reserving = true;
    RetainedReservationPermit? permit;
    try {
      if (!_matchesReview(review)) return null;
      _attempted = true;
      final prior = await _freshObservation();
      if (prior == null || prior.hold != null || !_matchesReview(review)) {
        return null;
      }

      final hold = (
        reservation: review.reservation,
        targetBinding: review.targetBinding,
      );
      permit = RetainedReservationPermit._(
        prior,
        hold,
        () => _matchesReview(review),
      );
      _pendingPermit = permit;
      final write = await _store.compareAndReserve(prior, hold, permit);
      permit._retire();
      if (!permit._claimed ||
          write is! RetainedHoldCommitted ||
          !prior._matches(write.predecessor) ||
          !_matchesReview(review)) {
        return null;
      }
      final committed = write.successor;
      if (!_validImage(committed) ||
          committed.revision != prior.revision + 1 ||
          committed.digest == prior.digest ||
          committed.hold != hold) {
        return null;
      }

      final checked = await _freshObservation();
      if (checked == null ||
          identical(checked, committed) ||
          !committed._matches(checked) ||
          !_matchesReview(review)) {
        return null;
      }
      return RetainedInertApproval._(() => _confirmHeld(review, checked));
    } on Object {
      return null;
    } finally {
      permit?._retire();
      if (identical(permit, _pendingPermit)) _pendingPermit = null;
      _reserving = false;
    }
  }

  Future<RetainedInertResult> _confirmHeld(
    RetainedPowerReview review,
    RetainedHoldImage checked,
  ) async {
    try {
      if (!_matchesReview(review)) return RetainedInertResult.unavailable;
      final current = await _freshObservation();
      return current != null &&
              !identical(current, checked) &&
              checked._matches(current) &&
              _matchesReview(review)
          ? RetainedInertResult.observed
          : RetainedInertResult.unavailable;
    } on Object {
      return RetainedInertResult.unavailable;
    }
  }
}
