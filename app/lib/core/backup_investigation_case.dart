part of 'app_controller.dart';

enum BackupInvestigationStage { workerSelected, retired }

/// A bounded task window is never all backup history, even with no reported
/// node errors. These UTC dates are distinct observations; the worker interval
/// is not an archive timestamp. No guest, job, actor, raw exit or task log is
/// exposed to presentation or handoff consumers.
final class BackupInvestigationObservation {
  const BackupInvestigationObservation._({
    required this.inventoryObservedAt,
    required this.historyObservedAt,
    required this.workerStartedAt,
    required this.workerEndedAt,
    required this.deniedNodes,
    required this.unavailableNodes,
  });

  final DateTime inventoryObservedAt;
  final DateTime historyObservedAt;
  final DateTime workerStartedAt;
  final DateTime workerEndedAt;
  final int deniedNodes;
  final int unavailableNodes;
}

/// One explicitly selected observation. No background work or storage.
/// Re-read [current] at render and activation; retire on route/controller
/// replacement or backgrounding. A retired investigation cannot be reopened.
final class BackupInvestigationCase {
  BackupInvestigationCase._(
    this._observation,
    this._currentSource,
    this._scope,
    this._worker,
  );

  BackupInvestigationObservation? _observation;
  bool Function()? _currentSource;
  BackupTaskFollowupScope? _scope;
  ObservedBackupWorker? _worker;
  bool _inspectionRequested = false;

  /// Checks object identity, not just equal task IDs. Gives later read
  /// adapters an owner check without disclosing a raw UPID or actor.
  bool isCurrentFor(
    BackupTaskFollowupScope scope,
    ObservedBackupWorker worker,
  ) =>
      current != null && identical(_scope, scope) && identical(_worker, worker);

  BackupInvestigationObservation? get current {
    if (_currentSource?.call() != true) retire();
    return _observation;
  }

  BackupInvestigationStage get stage => current == null
      ? BackupInvestigationStage.retired
      : BackupInvestigationStage.workerSelected;

  void retire() {
    _observation = null;
    _currentSource = null;
    _scope = null;
    _worker = null;
  }
}

final _backupCaseUncertainExit = RegExp(
  r'^(?:warnings\s*:|unable to get last line from task log)|^unexpected status$',
  caseSensitive: false,
);
final _backupCaseUnsafeText = RegExp(
  r'[\p{Default_Ignorable_Code_Point}\p{Cc}\p{Cs}\p{Zl}\p{Zp}]',
  unicode: true,
);

extension BackupInvestigationAdmission on AppController {
  /// Narrows (never changes) follow-up eligibility. The selected object must
  /// belong to the very same accepted report. IDs and times only corroborate
  /// the reported worker; neither identifies today's guest or any archive.
  BackupInvestigationCase? beginBackupInvestigation(
    BackupTaskFollowupScope scope,
    ObservedBackupWorker selected,
  ) {
    final id = currentBackupFollowupTask(scope, selected);
    if (id == null || selected.outcome != BackupWorkerOutcome.reportedNonOk) {
      return null;
    }
    final window = scope._window;
    final inventory = window.inventory;
    final history = window.history;
    if (inventory.fetchedAt.microsecondsSinceEpoch <= 0 ||
        inventory.fetchedAt.isAfter(window.readAt) ||
        !inventory.haLocationIdentitiesConsistent ||
        inventory.nodes.length > 256 ||
        history.values.length > BackupTaskFollowupReport.maxRows ||
        history.malformedRecords != 0 ||
        history.omittedRecords != 0 ||
        history.permissionDeniedNodes < 0 ||
        history.failedNodes < 0 ||
        history.permissionDeniedNodes > inventory.nodes.length ||
        history.failedNodes >
            inventory.nodes.length - history.permissionDeniedNodes) {
      // An unreadable/omitted row may make another claim to this process.
      return null;
    }
    final roster = <String>{};
    final exactNodes = <String>{};
    for (final node in inventory.nodes) {
      final name = node.name;
      if (name.length > 63 ||
          !Node.isExactTargetName(name) ||
          name.trim() != name ||
          name.toLowerCase() == 'unknown' ||
          !roster.add(name.toLowerCase())) {
        return null;
      }
      exactNodes.add(name);
    }
    final reportedNodes = <String>{};
    final claim = workerProcessClaim(id.upid);
    if (claim == null) return null;
    RecentServerTask? selectedRow;
    for (final row in history.values) {
      // A disputed row may claim this process under a different operation,
      // resource ID, hexadecimal spelling, reported node or timestamp.
      if (row.upid.length > 512) return null;
      final other = workerProcessClaim(row.upid);
      if (other == null ||
          other.node != row.node ||
          !exactNodes.contains(row.node)) {
        return null;
      }
      reportedNodes.add(row.node);
      if (other.node != claim.node ||
          other.pid != claim.pid ||
          other.processStart != claim.processStart) {
        continue;
      }
      if (row.node != id.node || row.upid != id.upid || selectedRow != null) {
        return null;
      }
      selectedRow = row;
    }
    // A node that supplied a visible row cannot also count as denied or
    // failed. This bound says nothing about nodes with no visible tasks.
    if (history.permissionDeniedNodes + history.failedNodes >
        exactNodes.length - reportedNodes.length) {
      return null;
    }
    final row = selectedRow;
    if (row == null ||
        row.operation != 'vzdump' ||
        selected.vmid == null ||
        !row.directPowerIdExact ||
        !row.directPowerResultExact ||
        row.resourceId != selected.vmid.toString()) {
      return null;
    }
    final fields = id.upid.split(':');
    final actor = row.actor;
    final exit = row.exitStatus;
    if (fields[5] != 'vzdump' ||
        fields[6] != row.resourceId ||
        actor == null ||
        actor != fields[7] ||
        actor.length > 193 ||
        _backupCaseUnsafeText.hasMatch(actor) ||
        exit == null ||
        exit.length > 500 ||
        _backupCaseUnsafeText.hasMatch(exit) ||
        _backupCaseUncertainExit.hasMatch(exit)) {
      return null;
    }
    final times = observedWorkerTimes(
      row,
      window.readAt,
      allowSameSecond: true,
    );
    if (times == null || times.result != TemporalWorkerResult.nonOk) {
      return null;
    }
    return BackupInvestigationCase._(
      BackupInvestigationObservation._(
        inventoryObservedAt: inventory.fetchedAt.toUtc(),
        historyObservedAt: window.readAt.toUtc(),
        workerStartedAt: times.startedAt,
        workerEndedAt: times.endedAt,
        deniedNodes: history.permissionDeniedNodes,
        unavailableNodes: history.failedNodes,
      ),
      () => isBackupTaskFollowupCurrent(scope),
      scope,
      selected,
    );
  }
}

/// Result of one explicitly requested read of this exact task. Values describe
/// the returned status and first log page only, not history or guest health.
final class BackupInvestigationInspection {
  const BackupInvestigationInspection._({
    required this.readAt,
    required this.worker,
    required this.logCoverage,
  });

  final DateTime readAt;
  final TaskWorkerObservation worker;
  final TaskLogCoverage logCoverage;
}

extension BackupInvestigationRead on AppController {
  /// The raw detail never leaves this adapter. The existing exact follow-up
  /// reader rechecks authorization before, between, and after its two GETs.
  Future<BackupInvestigationInspection?> readBackupInvestigation(
    BackupInvestigationCase investigation, {
    required bool Function() workspaceCurrent,
  }) async {
    final scope = investigation._scope;
    final worker = investigation._worker;
    if (scope == null || worker == null || investigation._inspectionRequested) {
      return null;
    }
    bool current() =>
        workspaceCurrent() &&
        investigation.isCurrentFor(scope, worker) &&
        isBackupTaskFollowupCurrent(scope);
    if (!current()) return null;
    investigation._inspectionRequested = true;
    final requestedAt = _inventoryClock();
    final detail = await inspectBackupFollowupTask(
      scope,
      worker,
      reviewOpen: current,
      requiresBackupInvestigationReceipt: true,
    );
    if (detail == null || !current()) return null;
    final readAt = _inventoryClock().toUtc();
    if (readAt.isBefore(requestedAt)) return null;
    final observations = TaskInsights.fromInspection(
      detail,
      pageStart: 0,
      haRequest: false,
    );
    return BackupInvestigationInspection._(
      readAt: readAt,
      worker: observations.worker,
      logCoverage: observations.logCoverage,
    );
  }
}

extension BackupInvestigationHandoffClock on AppController {
  /// Use the same UTC clock as the two read receipts. This does not establish
  /// route ownership; the workspace still has to check it at activation.
  DateTime? backupInvestigationHandoffTime(
    BackupInvestigationCase investigation,
  ) {
    final scope = investigation._scope;
    if (scope == null ||
        investigation.current == null ||
        !isBackupTaskFollowupCurrent(scope)) {
      return null;
    }
    return _inventoryClock().toUtc();
  }
}
