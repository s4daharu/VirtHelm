import 'package:virthelm/core/models.dart';

part 'restore_qemu_post_dispatch.dart';

typedef RestoreFixtureReceipt = ({int id, String kind, String node, int vmid});

enum RestoreFixtureTask { running, succeeded, failed, unknown }

/// Opaque identity for a synthetic cluster. Reuse the same object for all
/// rehearsals of that origin, including replacement rehearsal instances.
final class RestoreFixtureOrigin {}

/// Bounded claims within one offline fixture universe, not a server lock.
/// Accepted claims remain for the ledger's lifetime: no modeled outcome or
/// absence in an inventory proves that a target can be safely reused.
final class RestoreFixtureReservations {
  RestoreFixtureReservations({required this._capacity});

  final int _capacity;
  final _claims = <(RestoreFixtureOrigin, int)>{};

  // A VMID belongs to the entire synthetic origin, regardless of guest kind,
  // archive, node or datastore. A nonpositive capacity admits no claims.
  bool _claim(RestoreFixtureOrigin origin, int targetVmid) =>
      _claims.length < _capacity && _claims.add((origin, targetVmid));
}

enum RestoreRehearsalState {
  reviewing,
  confirmed,
  reservationBlocked,
  awaitingReceipt,
  tracking,
  unknown,
  taskFailed,
  taskSucceeded,
  targetObserved,
  expired,
}

/// A synchronous, test-only rehearsal for a single synthetic restore intent.
/// Callers supply ordered observations and monotonic elapsed time. The positive
/// window begins at submission and is checked on input or state reads, without
/// a timer. Explicit scope expiry is also supported. No application state or
/// server is used.
final class RestoreRehearsal {
  RestoreRehearsal(
    this._review, {
    required int reviewObservation,
    required this._elapsed,
    required this._trackingWindow,
    required this._reservations,
    required this._origin,
  }) : _lastObservation = reviewObservation {
    if (reviewObservation < 0 || _trackingWindow <= Duration.zero) expire();
  }

  final GuestRestorePlanPreflight _review;
  final Duration Function() _elapsed;
  final Duration _trackingWindow;
  final RestoreFixtureReservations _reservations;
  final RestoreFixtureOrigin _origin;
  int _lastObservation;
  Duration? _trackingStarted;
  Duration _lastElapsed = Duration.zero;
  RestoreFixtureReceipt? _receipt;
  QemuRestorePostDispatch? _qemuEvidence;
  bool _confirmedWithSeparateReview = false;
  bool _expired = false;
  int _intentCount = 0;
  RestoreRehearsalState _state = RestoreRehearsalState.reviewing;

  RestoreRehearsalState get state {
    _scopeCurrent();
    return _qemuEvidence?._rehearsalState ?? _state;
  }

  int get intentCount => _intentCount;

  bool confirm(
    String typedVmid, {
    required GuestRestorePlanPreflight refreshed,
    required int observation,
  }) {
    if (!_scopeCurrent() ||
        _state != RestoreRehearsalState.reviewing ||
        !_advance(observation) ||
        typedVmid != _review.targetVmid.toString() ||
        !_complete(_review) ||
        !_complete(refreshed) ||
        _identity(_review) != _identity(refreshed)) {
      return false;
    }
    _confirmedWithSeparateReview = !identical(refreshed, _review);
    _state = RestoreRehearsalState.confirmed;
    return true;
  }

  bool submit({required int observation}) {
    if (!_scopeCurrent() || _state != RestoreRehearsalState.confirmed) {
      return false;
    }
    final started = _elapsed();
    if (observation != _lastObservation || started.isNegative) {
      expire();
      return false;
    }
    if (!_reservations._claim(_origin, _review.targetVmid)) {
      _state = RestoreRehearsalState.reservationBlocked;
      return false;
    }
    _trackingStarted = started;
    _lastElapsed = started;
    _intentCount++;
    _state = RestoreRehearsalState.awaitingReceipt;
    return true;
  }

  /// Model one inert QEMU intent, then use only exact wire-shaped fixture
  /// observations. There is no corresponding code path in the application.
  QemuRestorePostDispatch? submitQemuEvidence({
    required int observation,
    required int preSubmitServerSecond,
    required String fixtureUser,
    required String fixtureToken,
  }) {
    if (_review.sourceArchive.kind != 'qemu' ||
        !_confirmedWithSeparateReview ||
        observation < 0 ||
        observation >= _maxQemuObservation ||
        !_plausibleQemuSecond(preSubmitServerSecond) ||
        !_qemuFixtureUser.hasMatch(fixtureUser) ||
        !_qemuFixtureToken.hasMatch(fixtureToken) ||
        !submit(observation: observation)) {
      return null;
    }
    return _qemuEvidence = QemuRestorePostDispatch._(
      this,
      preSubmitServerSecond,
      fixtureUser,
      fixtureToken,
      observation,
    );
  }

  void acceptReceipt(RestoreFixtureReceipt? receipt) {
    if (_qemuEvidence != null ||
        !_scopeCurrent() ||
        _state != RestoreRehearsalState.awaitingReceipt) {
      return;
    }
    if (receipt == null ||
        receipt.id <= 0 ||
        receipt.node != _review.targetNode ||
        receipt.kind != _review.sourceArchive.kind ||
        receipt.vmid != _review.targetVmid) {
      _state = RestoreRehearsalState.unknown;
      return;
    }
    _receipt = receipt;
    _state = RestoreRehearsalState.tracking;
  }

  void observeTask(
    RestoreFixtureReceipt receipt,
    RestoreFixtureTask result, {
    required int observation,
  }) {
    if (_qemuEvidence != null ||
        !_scopeCurrent() ||
        _state != RestoreRehearsalState.tracking ||
        !_advance(observation)) {
      return;
    }
    _state = receipt != _receipt
        ? RestoreRehearsalState.unknown
        : switch (result) {
            RestoreFixtureTask.running => RestoreRehearsalState.tracking,
            RestoreFixtureTask.failed => RestoreRehearsalState.taskFailed,
            RestoreFixtureTask.succeeded => RestoreRehearsalState.taskSucceeded,
            RestoreFixtureTask.unknown => RestoreRehearsalState.unknown,
          };
  }

  void observeInventory(
    List<Guest> guests, {
    required bool complete,
    required int observation,
  }) {
    if (_qemuEvidence != null ||
        !_scopeCurrent() ||
        _state != RestoreRehearsalState.taskSucceeded ||
        !_advance(observation) ||
        !complete) {
      return;
    }
    final matches = guests.where((guest) => guest.vmid == _review.targetVmid);
    if (matches.length != 1) return;
    final candidate = matches.single;
    if (candidate.node == _review.targetNode &&
        candidate.kind == _review.sourceArchive.kind &&
        candidate.isStopped &&
        !candidate.isTemplate) {
      _state = RestoreRehearsalState.targetObserved;
    }
  }

  void expire() {
    _expired = true;
    _qemuEvidence?._retire();
    _state = switch (_state) {
      RestoreRehearsalState.reviewing ||
      RestoreRehearsalState.confirmed => RestoreRehearsalState.expired,
      RestoreRehearsalState.awaitingReceipt ||
      RestoreRehearsalState.tracking => RestoreRehearsalState.unknown,
      final previous => previous,
    };
  }

  bool _scopeCurrent() {
    if (_expired) return false;
    final started = _trackingStarted;
    if (started == null) return true;
    final current = _elapsed();
    // Difference, rather than an absolute deadline, avoids adding durations.
    if (current < _lastElapsed || current - started >= _trackingWindow) {
      expire();
      return false;
    }
    _lastElapsed = current;
    return true;
  }

  bool _advance(int observation) {
    if (observation < 0 || observation <= _lastObservation) return false;
    _lastObservation = observation;
    return true;
  }

  static bool _complete(GuestRestorePlanPreflight plan) {
    final source = plan.sourceArchive;
    final target = GuestRestorePlanRequest(
      targetNode: plan.targetNode,
      targetVmid: plan.targetVmid,
      targetStorage: plan.targetStorage,
    );
    final created = source.createdAt;
    return target.isValid &&
        Node.isExactTargetName(plan.targetNode) &&
        plan.targetStorage == plan.targetStorage.trim() &&
        source.node == plan.targetNode &&
        source.vmid >= 100 &&
        source.vmid <= 999999999 &&
        source.vmid != plan.targetVmid &&
        (source.kind == 'qemu' || source.kind == 'lxc') &&
        RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$').hasMatch(source.storage) &&
        source.volid.startsWith('${source.storage}:') &&
        source.volid.length > source.storage.length + 1 &&
        created != null &&
        created.millisecondsSinceEpoch > 0 &&
        plan.preflightComplete &&
        plan.blockers.isEmpty &&
        plan.sourceArchiveVisible &&
        plan.sourceStorageUsable &&
        plan.targetNodeOnline &&
        plan.targetVmidAvailable &&
        plan.targetStorageUsable &&
        plan.vmAllocateAvailable &&
        plan.datastoreAllocateSpaceAvailable &&
        plan.storageReadComplete;
  }

  static (String, String, String, int, int?, String, int, String) _identity(
    GuestRestorePlanPreflight plan,
  ) => (
    plan.sourceArchive.kind,
    plan.sourceArchive.storage,
    plan.sourceArchive.volid,
    plan.sourceArchive.vmid,
    plan.sourceArchive.createdAt?.microsecondsSinceEpoch,
    plan.targetNode,
    plan.targetVmid,
    plan.targetStorage,
  );
}
