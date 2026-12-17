import 'dart:async';

import 'guest_power_outcomes.dart';
import 'guest_power_recovery_journal.dart';
import 'models.dart';

typedef PowerBatchFixtureScope = ({
  PowerBatchSession session,
  String configurationId,
  Object route,
  int foregroundEpoch,
  int networkEpoch,
  int authorizationEpoch,
  int observation,
});

enum PowerBatchFixtureEvent { recheck, submit, status, reconcile }

typedef PowerBatchFixtureCall = ({
  PowerBatchFixtureEvent kind,
  Guest guest,
  GuestAction action,
});

/// Data, not callbacks or a client. Futures allow fixtures to delay replies.
final class PowerBatchFixtureScript {
  PowerBatchFixtureScript({
    required this.finding,
    FutureOr<Inventory?> recheck,
    FutureOr<String?> receipt,
    List<FutureOr<ServerTaskStatus?>> statuses = const [],
    FutureOr<Inventory?> reconcile,
  }) : recheck = _fixtureFuture(recheck),
       receipt = _fixtureFuture(receipt),
       statuses = List.unmodifiable(statuses.map(_fixtureFuture)),
       reconcile = _fixtureFuture(reconcile);

  final GuestPowerReviewFinding finding;
  final FutureOr<Inventory?> recheck;
  final FutureOr<String?> receipt;
  final List<FutureOr<ServerTaskStatus?>> statuses;
  final FutureOr<Inventory?> reconcile;
}

// Observe failures as soon as a script takes ownership, even if its row is
// omitted or cancellation prevents the runner from reaching a later step.
FutureOr<T?> _fixtureFuture<T>(FutureOr<T?> value) => value is Future<T?>
    ? value.then<T?>(
        (result) => result,
        onError: (Object _, StackTrace _) => null,
      )
    : value;

/// The only supported gateway is a final in-memory fixture. A submit event
/// records an intent in the trace; there are no request paths or transport.
final class PowerBatchFixtureGateway {
  PowerBatchFixtureGateway(
    Map<Guest, PowerBatchFixtureScript> script, {
    required this._journal,
  }) : _script = Map.unmodifiable(
         Map<Guest, PowerBatchFixtureScript>.identity()..addAll(script),
       );

  final Map<Guest, PowerBatchFixtureScript> _script;
  final _events = <PowerBatchFixtureCall>[];
  final PowerRecoveryJournal _journal;
  bool _busy = false;

  List<PowerBatchFixtureCall> get events => List.unmodifiable(_events);

  FutureOr<T?> _step<T>(
    PowerBatchFixtureEvent kind,
    Guest guest,
    GuestAction action,
    FutureOr<T?> Function(PowerBatchFixtureScript) response,
  ) {
    _events.add((kind: kind, guest: guest, action: action));
    final row = _script[guest];
    return row == null ? null : response(row);
  }
}

/// One opaque confirmation for one exact set of selected rows in one fixture.
final class PowerBatchFixtureConfirmation {
  PowerBatchFixtureConfirmation._(this._targets);
  final List<Guest> _targets;
}

/// Fake-only sequential execution. Never instantiate this as an app route,
/// authorization gate or durable operation journal.
final class PowerBatchExecutionFixture {
  PowerBatchExecutionFixture({
    required PowerBatchFixtureScope scope,
    required this._currentScope,
    required GuestAction action,
    required Map<Guest, GuestPowerReviewFinding> review,
    required this._gateway,
    DateTime Function()? clock,
    Duration stepTimeout = const Duration(seconds: 5),
  }) : _scope = scope,
       _action = action,
       _reviewOrder = List.unmodifiable(review.keys),
       _outcomes = PowerBatchOutcomes(
         session: scope.session,
         action: action,
         review: review,
         clock: clock,
       ),
       _clock = clock ?? DateTime.now,
       _stepTimeout = stepTimeout {
    if (scope.foregroundEpoch < 0 ||
        scope.networkEpoch < 0 ||
        scope.authorizationEpoch < 0 ||
        scope.observation < 0 ||
        stepTimeout <= Duration.zero ||
        stepTimeout > const Duration(seconds: 5)) {
      throw ArgumentError('Invalid fixture scope or step timeout.');
    }
  }

  final PowerBatchFixtureScope _scope;
  final PowerBatchFixtureScope? Function() _currentScope;
  final GuestAction _action;
  final List<Guest> _reviewOrder;
  final PowerBatchOutcomes _outcomes;
  final PowerBatchFixtureGateway _gateway;
  final DateTime Function() _clock;
  final Duration _stepTimeout;
  final _preflights = Map<Guest, GuestPowerReviewFinding>.identity();
  PowerBatchFixtureConfirmation? _approval;
  bool _consumed = false;
  bool _cancelled = false;

  PowerBatchStage? stage(Guest target) => _outcomes.stage(target);
  OperationOutcome? taskOutcome(Guest target) => _outcomes.taskOutcome(target);
  GuestPowerReviewFinding? preflight(Guest target) => _preflights[target];

  /// Approve only the exact explicitly picked rows, not an inferred subset.
  /// Keep the original review order rather than reordering at confirmation.
  PowerBatchFixtureConfirmation? confirm(
    GuestAction action,
    List<Guest> targets,
  ) {
    if (!_current() ||
        _approval != null ||
        action != _action ||
        targets.isEmpty ||
        targets.length > 10) {
      return null;
    }
    final selected = Set<Guest>.identity();
    for (final target in targets) {
      if (stage(target) != PowerBatchStage.reviewed || !selected.add(target)) {
        return null;
      }
    }
    return _approval = PowerBatchFixtureConfirmation._(
      List.unmodifiable(_reviewOrder.where(selected.contains)),
    );
  }

  /// A false return means this invocation started nothing. True means it
  /// consumed the approval and ran the fixture, not that any guest succeeded.
  Future<bool> run(PowerBatchFixtureConfirmation confirmation) async {
    if (!identical(confirmation, _approval) ||
        _consumed ||
        !_current() ||
        _gateway._busy) {
      return false;
    }
    _consumed = true;
    _gateway._busy = true;
    try {
      for (final guest in confirmation._targets) {
        if (!_current()) break;
        await _runGuest(guest);
      }
      return true;
    } finally {
      _gateway._busy = false;
    }
  }

  void cancel() => _cancelled = true;

  bool _current() {
    if (_cancelled) return false;
    final now = _currentScope();
    if (_cancelled ||
        now == null ||
        now.session != _scope.session ||
        now.configurationId != _scope.configurationId ||
        !identical(now.route, _scope.route) ||
        now.foregroundEpoch != _scope.foregroundEpoch ||
        now.networkEpoch != _scope.networkEpoch ||
        now.authorizationEpoch != _scope.authorizationEpoch ||
        now.observation != _scope.observation) {
      cancel();
      return false;
    }
    return true;
  }

  Future<T?> _step<T>(
    PowerBatchFixtureEvent kind,
    Guest guest,
    FutureOr<T?> Function(PowerBatchFixtureScript) response,
  ) async {
    try {
      return await Future<T?>.value(
        _gateway._step(kind, guest, _action, response),
      ).timeout(_stepTimeout);
    } catch (_) {
      return null;
    }
  }

  Future<void> _runGuest(Guest guest) async {
    final scope = _scope.session;
    final journal = _gateway._journal;
    final binding = (
      profileId: scope.profileId,
      configurationId: _scope.configurationId,
    );
    final started = _clock();
    if (!_current()) return;
    final hold = journal.condition(binding, guest.vmid);
    if (hold != PowerHoldState.clear) {
      _preflights[guest] = _holdFinding(hold);
      return;
    }
    final inventory = await _step(
      PowerBatchFixtureEvent.recheck,
      guest,
      (script) => script.recheck,
    );
    if (!_current()) return;
    final finding = _gateway._script[guest]?.finding;
    final recheck = _check(guest, finding, inventory, started);
    if (!_current()) return;
    _preflights[guest] = recheck;
    if (recheck == GuestPowerReviewFinding.expired) cancel();
    if (recheck != GuestPowerReviewFinding.checkedMatch) return;

    // The journal is the only unresolved-hold authority. A failed or lost
    // acknowledgement never permits a synthetic submit, even if it persisted.
    final lease = journal.reserve(binding, guest, _action);
    if (lease == null) {
      _preflights[guest] = _holdFinding(journal.condition(binding, guest.vmid));
      return;
    }
    if (!_current()) return;
    if (!journal.canDispatchFixtureSubmit(lease)) {
      _preflights[guest] = _holdFinding(journal.condition(binding, guest.vmid));
      return;
    }
    final upid = await _step(
      PowerBatchFixtureEvent.submit,
      guest,
      (script) => script.receipt,
    );
    final savedReceipt = _current() && journal.recordReceipt(lease, upid);
    _outcomes.recordReceipt(
      scope,
      guest,
      savedReceipt &&
              upid != null &&
              _current() &&
              journal.canDispatchFixturePoll(lease, upid)
          ? upid
          : null,
    );
    if (stage(guest) != PowerBatchStage.running) return;
    final task = (node: guest.node, upid: upid!);
    bool currentReceipt() =>
        _current() && journal.canDispatchFixturePoll(lease, task.upid);
    ServerTaskStatus? status;
    for (var i = 0; i < 3; i++) {
      if (!currentReceipt()) {
        _outcomes.recordStatus(scope, guest, task, null);
        return;
      }
      status = await _step(
        PowerBatchFixtureEvent.status,
        guest,
        (script) => i >= script.statuses.length ? null : script.statuses[i],
      );
      _outcomes.recordStatus(
        scope,
        guest,
        task,
        currentReceipt() ? status : null,
      );
      if (stage(guest) != PowerBatchStage.running) break;
    }
    if (stage(guest) == PowerBatchStage.running) {
      _outcomes.recordStatus(scope, guest, task, null);
      return;
    }

    if (stage(guest) != PowerBatchStage.awaitingInventory || status == null) {
      return;
    }
    final read = journal.beginReconciliation(
      binding,
      guest,
      _action,
      receipt: task.upid,
      status: status,
    );
    if (read == null ||
        !_current() ||
        !journal.canDispatchFixtureReconciliation(read, binding)) {
      _outcomes.recordJournalReconciliation(scope, guest, committed: false);
      return;
    }
    final reconciled = await _step(
      PowerBatchFixtureEvent.reconcile,
      guest,
      (script) => script.reconcile,
    );
    final committed =
        _current() &&
        journal.finishReconciliation(
          read,
          binding,
          reconciled,
          canCommit: _current,
        );
    _outcomes.recordJournalReconciliation(scope, guest, committed: committed);
  }

  static GuestPowerReviewFinding _holdFinding(PowerHoldState state) =>
      state == PowerHoldState.blocked
      ? GuestPowerReviewFinding.unresolvedOperation
      : GuestPowerReviewFinding.readUnavailable;

  GuestPowerReviewFinding _check(
    Guest guest,
    GuestPowerReviewFinding? finding,
    Inventory? inventory,
    DateTime started,
  ) {
    if (finding != GuestPowerReviewFinding.checkedMatch) {
      return finding ?? GuestPowerReviewFinding.readUnavailable;
    }
    if (inventory == null) return GuestPowerReviewFinding.readUnavailable;
    final age = _clock().difference(inventory.fetchedAt);
    if (inventory.fetchedAt.isBefore(started) ||
        age.isNegative ||
        age >= const Duration(minutes: 2)) {
      return GuestPowerReviewFinding.readUnavailable;
    }
    if (inventory.malformedGuestRecords != 0) {
      return GuestPowerReviewFinding.ambiguousTarget;
    }
    final peers = inventory.guests.where((g) => g.vmid == guest.vmid).take(2);
    final nodes = inventory.nodes
        .where((node) => node.name.trim() == guest.node)
        .take(2);
    if (nodes.length != 1 ||
        nodes.single.name != guest.node ||
        nodes.single.status != 'online') {
      return GuestPowerReviewFinding.unconfirmedNode;
    }
    if (peers.length != 1) return GuestPowerReviewFinding.ambiguousTarget;
    final target = peers.single;
    if (target.kind != guest.kind ||
        target.node != guest.node ||
        target.name != guest.name ||
        target.isTemplate) {
      return GuestPowerReviewFinding.ambiguousTarget;
    }
    if (!_action.allowedFor(target) || target.status != guest.status) {
      return GuestPowerReviewFinding.stateChanged;
    }
    return GuestPowerReviewFinding.checkedMatch;
  }
}
