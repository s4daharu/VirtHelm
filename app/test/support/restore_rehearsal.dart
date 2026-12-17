import 'package:virthelm/core/models.dart';

typedef RestoreFixtureReceipt = ({int id, String kind, String node, int vmid});

enum RestoreFixtureTask { running, succeeded, failed, unknown }

enum RestoreRehearsalState {
  reviewing,
  confirmed,
  awaitingReceipt,
  tracking,
  unknown,
  taskFailed,
  taskSucceeded,
  targetObserved,
  expired,
}

/// A synchronous, test-only rehearsal for a single synthetic restore intent.
/// Callers supply evidence in observation order, and expire scope explicitly.
/// It owns neither application state nor any way to contact a server.
final class RestoreRehearsal {
  RestoreRehearsal(this._review, {required int reviewObservation})
    : _lastObservation = reviewObservation {
    if (reviewObservation < 0) expire();
  }

  final GuestRestorePlanPreflight _review;
  int _lastObservation;
  RestoreFixtureReceipt? _receipt;
  bool _expired = false;
  int _intentCount = 0;
  RestoreRehearsalState _state = RestoreRehearsalState.reviewing;

  RestoreRehearsalState get state => _state;
  int get intentCount => _intentCount;

  bool confirm(
    String typedVmid, {
    required GuestRestorePlanPreflight refreshed,
    required int observation,
  }) {
    if (_state != RestoreRehearsalState.reviewing ||
        !_advance(observation) ||
        typedVmid != _review.targetVmid.toString() ||
        !_complete(_review) ||
        !_complete(refreshed) ||
        _identity(_review) != _identity(refreshed)) {
      return false;
    }
    _state = RestoreRehearsalState.confirmed;
    return true;
  }

  bool submit({required int observation}) {
    if (_expired || _state != RestoreRehearsalState.confirmed) return false;
    if (observation != _lastObservation) {
      expire();
      return false;
    }
    _intentCount++;
    _state = RestoreRehearsalState.awaitingReceipt;
    return true;
  }

  void acceptReceipt(RestoreFixtureReceipt? receipt) {
    if (_expired || _state != RestoreRehearsalState.awaitingReceipt) return;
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
    if (_state != RestoreRehearsalState.tracking || !_advance(observation)) {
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
    if (_state != RestoreRehearsalState.taskSucceeded ||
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
    _state = switch (_state) {
      RestoreRehearsalState.reviewing ||
      RestoreRehearsalState.confirmed => RestoreRehearsalState.expired,
      RestoreRehearsalState.awaitingReceipt ||
      RestoreRehearsalState.tracking => RestoreRehearsalState.unknown,
      final previous => previous,
    };
  }

  bool _advance(int observation) {
    if (_expired || observation < 0 || observation <= _lastObservation) {
      return false;
    }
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
