import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import 'alert_rules.dart';
import 'connection_site_groups.dart';
import 'app_preferences.dart';
import 'backup_destination.dart';
import 'backup_schedule.dart';
import 'backup_task_followup.dart';
import 'background_checks.dart';
import 'ceph_inventory.dart';
import 'ceph_status.dart';
import 'cluster_status.dart';
import 'replication_configuration.dart';
import 'datacenter_firewall.dart';
import 'ha_status.dart';
import 'health_widget.dart';
import 'connection_audit.dart';
import 'device_connectivity.dart';
import 'foreground_notifications.dart';
import 'home_layout.dart';
import 'foreground_rule_evidence.dart';
import 'guest_backup_overview.dart';
import 'guest_filesystems.dart';
import 'guest_firewall.dart';
import 'guest_network.dart';
import 'guest_power_timeline.dart';
import 'guest_os.dart';
import 'guest_notes.dart';
import 'guest_saved_view.dart';
import 'portable_guest_filter.dart';
import 'incident_center.dart';
import 'incident_history.dart';
import 'incident_node_timeline.dart';
import 'incident_triage.dart';
import 'models.dart';
import 'node_certificates.dart';
import 'node_clock.dart';
import 'node_disks.dart';
import 'node_firewall.dart';
import 'firewall_rules.dart';
import 'node_interfaces.dart';
import 'node_services.dart';
import 'node_versions.dart';
import 'notification_navigation.dart';
import 'offline_inventory.dart';
import 'offline_overview.dart';
import 'profile_portability.dart';
import 'profile_repository.dart';
import 'saved_counts_pair_labels.dart';
import 'rejected_connection_recovery.dart';
import 'pve_api.dart';
import 'restore_archive_config.dart';
import 'sdn_inventory.dart';
import 'storage_content.dart';
import 'storage_node_comparison.dart';
import 'task_insights.dart';
import 'task_audit.dart';
import 'task_current_guest.dart';
import 'task_temporal_context.dart';
import 'task_worker_repeats.dart';
import 'zfs_pools.dart';

part 'backup_investigation_case.dart';

typedef ReadConnectionSession = ({
  String profileId,
  int generation,
  int networkEpoch,
  int authEpoch,
  Object configuration,
});

typedef SavedCredentialObservation = ({
  String profileId,
  int generation,
  Object configuration,
});

typedef ForegroundReadSession = ({
  ReadConnectionSession connection,
  int foregroundEpoch,
});

typedef OfflineCacheClearReview = ({
  String profileId,
  String name,
  String endpoint,
  bool allowInvalidCertificates,
  Object configuration,
  Object? cacheRevision,
  int generation,
  int foregroundEpoch,
});

final class InactiveSavedCountsReview {
  InactiveSavedCountsReview._(
    this._profileId,
    this._generation,
    this._foregroundEpoch,
    this._review,
  );

  final String _profileId;
  final int _generation, _foregroundEpoch;
  final SavedOfflineCountsReview _review;
}

/// One explicit review of two different *saved connections*, not clusters.
final class SavedCountsPairReview {
  SavedCountsPairReview._(
    this._owner,
    this.active,
    this.selected,
    this._generation,
    this._foregroundEpoch,
    this._activeCounts,
    this._selectedCounts,
  );
  final AppController _owner;
  final ConnectionProfile active, selected;
  final int _generation, _foregroundEpoch;
  final SavedOfflineCountsReview _activeCounts, _selectedCounts;
  bool _retired = false;
}

/// Ephemeral, counts-only review of one explicitly chosen local label.
final class SiteOverviewReview {
  SiteOverviewReview._(
    this._owner,
    this.site,
    this.members,
    this._session,
    this._revision,
    this._roster,
    this._configs,
  );
  final AppController _owner;
  final String site;
  final List<ConnectionProfile> members;
  final (int, int, int, int, String?) _session;
  final Object _revision;
  final ConnectionSiteRoster _roster;
  final Map<String, Object> _configs;
  bool _retired = false;
}

/// Bound to one controller and the complete local profile metadata revision.
/// Uses the site roster evidence, never any saved counts or credentials.
final class SiteGroupRenameReview {
  SiteGroupRenameReview._(
    this._scope,
    this._revision,
    this._activePreference,
    this._activeIdentity,
  );
  final SiteOverviewReview _scope;
  final Object _revision;
  final String? _activePreference;
  final (String, String, String, bool)? _activeIdentity;
  String get source => _scope.site;
  List<ConnectionProfile> get members => _scope.members;
  bool accepts(String destination) =>
      _scope._roster.acceptsNewGroup(destination);
}

typedef RecentResourceScope = ({ForegroundReadSession session, int revision});
typedef ClusterObservationSession = ForegroundReadSession;
typedef MaintenanceReviewScope = ({
  ForegroundReadSession session,
  Inventory inventory,
  String node,
});
typedef ConnectionAuditSession = ForegroundReadSession;

typedef IncidentReviewSession = ({
  String profileId,
  int generation,
  int foregroundEpoch,
  int networkEpoch,
  int authEpoch,
});

typedef IncidentNotificationFocus = ({
  IncidentReviewSession session,
  IncidentTriageRecord occurrence,
});

typedef _HaLocationRead = ({
  ClusterObservationSession session,
  int revision,
  WeakReference<Inventory> ref,
  DateTime at,
  Stopwatch elapsed,
});

typedef _InventoryObservation = ({
  int generation,
  int revision,
  int networkEpoch,
  int authEpoch,
});

final class _InventoryWindowLifetime {
  _InventoryWindowLifetime(this.inventory, this.adoptedAt);

  final Inventory inventory;
  final DateTime adoptedAt;
  final Stopwatch _age = Stopwatch()..start();

  Duration? remaining(DateTime now, Duration maxAge) {
    final initialAge = adoptedAt.difference(inventory.fetchedAt);
    if (initialAge < Duration.zero || now.isBefore(adoptedAt)) return null;
    final fromWall = now.difference(inventory.fetchedAt);
    final fromElapsed = initialAge + _age.elapsed;
    final age = fromWall > fromElapsed ? fromWall : fromElapsed;
    return age < maxAge ? maxAge - age : null;
  }
}

final class _AcceptedServerTaskWindow {
  const _AcceptedServerTaskWindow({
    required this.lifetime,
    required this.observation,
    required this.foregroundEpoch,
    required this.readAt,
    required this.history,
  });

  final _InventoryWindowLifetime lifetime;
  Inventory get inventory => lifetime.inventory;
  final _InventoryObservation observation;
  final int foregroundEpoch;
  final DateTime readAt;
  final ReadCollection<RecentServerTask> history;
}

/// One in-memory Tasks observation. It cannot be reconstructed from the
/// generally visible (and sometimes stale) task list or from a saved route.
final class BackupTaskFollowupScope {
  const BackupTaskFollowupScope._(this.session, this.report, this._window);

  final ForegroundReadSession session;
  final BackupTaskFollowupReport report;
  final _AcceptedServerTaskWindow _window;
}

/// Identity of an already accepted recent-task observation. Replacing the
/// inventory or task window does not rebind an open comparison to new rows.
final class TaskTemporalContextScope {
  const TaskTemporalContextScope._(this.session, this.report, this._window);

  final ForegroundReadSession session;
  final TaskTemporalContext report;
  final _AcceptedServerTaskWindow _window;
}

/// Task-to-current-guest navigation from one accepted task/inventory window.
final class TaskCurrentGuestScope {
  const TaskCurrentGuestScope._(this.session, this._window, this.report);
  final ForegroundReadSession session;
  final _AcceptedServerTaskWindow _window;
  final TaskCurrentGuest report;
}

typedef _TimelineMarker = ({
  NodeIncidentAnchor anchor,
  ForegroundThresholdAlertRule? rule,
});

/// The selected occurrence and accepted task read must remain exactly current.
final class IncidentNodeTimelineScope {
  const IncidentNodeTimelineScope._(
    this._session,
    this._occurrence,
    this._marker,
    this._window,
    this.report,
  );

  final ForegroundReadSession _session;
  final IncidentTriageRecord _occurrence;
  final _TimelineMarker _marker;
  final _AcceptedServerTaskWindow _window;
  final IncidentNodeTimeline report;
}

/// A local observation anchored to the guest object in one accepted roster.
final class GuestPowerTimelineScope {
  const GuestPowerTimelineScope._(this._session, this._window, this.guest);
  final ForegroundReadSession _session;
  final _AcceptedServerTaskWindow _window;
  final Guest guest;
}

/// Captured while rendering the exact incident card. No task rows are scanned
/// until the operator opens the comparison.
final class IncidentGuestPowerScope {
  const IncidentGuestPowerScope._(
    this._occurrence,
    this.guestScope,
    this.evidence,
  );
  final IncidentTriageRecord _occurrence;
  final GuestPowerTimelineScope guestScope;
  final ForegroundRuleEvidence evidence;
}

/// Opt-in review bound to the task window that rendered the Tasks entry point.
final class TaskWorkerRepeatScope {
  TaskWorkerRepeatScope._(this._session, this._window);

  final ForegroundReadSession _session;
  final _AcceptedServerTaskWindow _window;
  late final TaskWorkerRepeatReport report = TaskWorkerRepeatReport.fromHistory(
    history: _window.history,
    observedNodes: _window.inventory.nodes,
    observedAt: _window.readAt,
  );
}

/// A local comparison bound to the exact adopted inventory and accepted
/// storage read. It cannot be rebound to a replacement that looks the same.
final class StorageNodeComparisonScope {
  const StorageNodeComparisonScope._(
    this.report,
    this.storageCoverage,
    this.inventoryLimited,
    this._lifetime,
    this._session,
  );
  final StorageNodeComparison report;
  final String? storageCoverage;
  final bool inventoryLimited;
  final _InventoryWindowLifetime _lifetime;
  final ForegroundReadSession _session;
}

typedef NodeObservationScope = ({
  ReadConnectionSession session,
  Inventory observation,
  String node,
  int foregroundEpoch,
});

typedef StorageContentScope = ({
  NodeObservationScope node,
  StoragePool storage,
});

typedef GuestNetworkScope = ({
  ReadConnectionSession session,
  Inventory observation,
  Guest guest,
  int foregroundEpoch,
});

typedef GuestConfigObservation = ({
  ReadConnectionSession session,
  Inventory observation,
  Guest guest,
  int foregroundEpoch,
});
typedef GuestNotesScope = GuestConfigObservation;
typedef GuestFirewallScope = GuestConfigObservation;

typedef GuestSnapshotScope = GuestConfigObservation;
typedef GuestCreateReviewScope = ({
  ForegroundReadSession session,
  Inventory inventory,
  GuestCreateRequest request,
});
typedef GuestCloneReviewScope = ({
  ForegroundReadSession session,
  Inventory inventory,
  Guest source,
  GuestCloneRequest request,
});
typedef GuestMigrationScope = ({
  GuestConfigObservation source,
  String targetNode,
});

typedef BackupScheduleSession = ({
  ReadConnectionSession connection,
  int foregroundEpoch,
});

final class GuestBackupScanScope {
  const GuestBackupScanScope._({
    required this.guest,
    required this.eligibleStorageIds,
    required this.discoveryLimited,
    required this._session,
    required this._inventory,
    required this._storages,
    required this._storageMessage,
  });

  final Guest guest;
  final List<String> eligibleStorageIds;
  final bool discoveryLimited;
  final ForegroundReadSession _session;
  final Inventory _inventory;
  final List<StoragePool> _storages;
  final String? _storageMessage;
}

typedef _HaMigrationDestination = ({
  int vmid,
  String kind,
  String name,
  String node,
});
typedef _HaPlacementCheck = ({
  _HaMigrationDestination destination,
  ForegroundReadSession session,
  Set<String> targets,
});

typedef _RestorePermissionRead = ({
  GuestPermissionSnapshot? snapshot,
  int? status,
});

final class _RestoreArchiveConfigLease {
  _RestoreArchiveConfigLease({
    required this.gateway,
    required this.session,
    required this.inventory,
    required this.storages,
  });

  final RestoreArchiveConfigGateway gateway;
  final ForegroundReadSession session;
  final Inventory inventory;
  final List<StoragePool> storages;
  final age = Stopwatch()..start();
  bool used = false;
}

final _reviewedRestoreSourceAclVersion = RegExp(
  r'^(?:8\.4|9\.2)(?:\.\d+)?(?:-\d+)?$',
);
final _restoreSourceStorageId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

typedef _PowerActionTarget = ({Guest guest, GuestAction action});
typedef _PowerWorkerCheck = ({
  _PowerActionTarget target,
  bool workerOk,
  ForegroundReadSession session,
});

enum _GuestSnapshotLifecycleAction { delete, rollback }

class AppController extends ChangeNotifier {
  AppController({
    required this.repository,
    GatewayFactory? gatewayFactory,
    ForegroundIncidentNotifier? incidentNotifier,
    BackgroundCheckScheduler? backgroundCheckScheduler,
    IncidentNavigationTargetResolver? incidentNavigationTargetResolver,
    DateTime Function()? inventoryClock,
    this.taskVerificationTtl = const Duration(minutes: 15),
  }) : _inventoryClock = inventoryClock ?? DateTime.now,
       _incidentNotifier =
           incidentNotifier ?? const AndroidForegroundIncidentNotifier(),
       _backgroundCheckScheduler =
           backgroundCheckScheduler ?? const AndroidBackgroundCheckScheduler(),
       _incidentNavigationTargetResolver =
           incidentNavigationTargetResolver ??
           const AndroidIncidentNotificationNavigation(),
       _factory =
           gatewayFactory ??
           ((profile, credentials) => DioPveGateway(profile, credentials));

  final ProfileRepository repository;
  final GatewayFactory _factory;
  final ForegroundIncidentNotifier _incidentNotifier;
  final BackgroundCheckScheduler _backgroundCheckScheduler;
  final IncidentNavigationTargetResolver _incidentNavigationTargetResolver;
  final DateTime Function() _inventoryClock;
  static const _inventoryFreshFor = Duration(minutes: 2);
  final Duration taskVerificationTtl;
  static const _restoreArchiveConfigMaxAge = Duration(minutes: 1);
  final _restoreArchiveConfigLeases = Expando<_RestoreArchiveConfigLease>();

  List<ConnectionProfile> profiles = [];
  ConnectionProfile? active;
  Inventory? inventory;
  // Display-only, last-known aggregate counts. Never a mutation snapshot.
  OfflineOverview? _cachedOverview;
  OfflineInventorySnapshot? _cachedInventory;
  bool offlineOverviewEnabled = false;
  bool offlineInventoryEnabled = false;
  Object? _offlineCacheScope;
  Object? _inventoryCacheRevision;
  int _offlineAuthEpoch = 0;
  int? _authRejectedGeneration;

  bool _validOfflineObservation(DateTime fetchedAt, Duration maxAge) {
    final age = _inventoryClock().difference(fetchedAt);
    return !_disposed && !age.isNegative && age < maxAge;
  }

  OfflineOverview? get cachedOverview {
    final cached = _cachedOverview;
    return cached != null &&
            _validOfflineObservation(cached.fetchedAt, OfflineOverview.maxAge)
        ? cached
        : null;
  }

  set cachedOverview(OfflineOverview? value) {
    _cachedOverview = value;
    _scheduleOfflineCacheExpiry();
  }

  OfflineInventorySnapshot? get cachedInventory {
    final cached = _cachedInventory;
    return cached != null &&
            _validOfflineObservation(
              cached.fetchedAt,
              OfflineInventorySnapshot.maxAge,
            )
        ? cached
        : null;
  }

  set cachedInventory(OfflineInventorySnapshot? value) {
    _cachedInventory = value;
    _scheduleOfflineCacheExpiry();
  }

  @override
  void addListener(VoidCallback listener) {
    final alreadyObserved = hasListeners;
    super.addListener(listener);
    if (!alreadyObserved) _scheduleOfflineCacheExpiry();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _offlineCacheExpiryTimer?.cancel();
      _offlineCacheExpiryTimer = null;
    }
  }

  void _scheduleOfflineCacheExpiry() {
    _offlineCacheExpiryTimer?.cancel();
    _offlineCacheExpiryTimer = null;
    _cachedOverview = cachedOverview;
    _cachedInventory = cachedInventory;
    if (!_foreground || _disposed || !hasListeners) return;
    final overview = _cachedOverview;
    final detail = _cachedInventory;
    final deadlines = [
      if (overview != null) overview.fetchedAt.add(OfflineOverview.maxAge),
      if (detail != null) detail.fetchedAt.add(OfflineInventorySnapshot.maxAge),
    ]..sort();
    if (deadlines.isEmpty) return;
    final deadline = deadlines.first;
    final remaining = deadline.difference(_inventoryClock());
    _offlineCacheExpiryTimer = Timer(remaining, () {
      if (_disposed) return;
      // Never prolong an observed lifetime if the wall clock moved backwards.
      if (overview != null &&
          identical(_cachedOverview, overview) &&
          !overview.fetchedAt.add(OfflineOverview.maxAge).isAfter(deadline)) {
        _cachedOverview = null;
      }
      if (detail != null &&
          identical(_cachedInventory, detail) &&
          !detail.fetchedAt
              .add(OfflineInventorySnapshot.maxAge)
              .isAfter(deadline)) {
        _cachedInventory = null;
      }
      _scheduleOfflineCacheExpiry();
      unawaited(repository.pruneOfflineCaches(_inventoryClock));
      _notify();
    });
  }

  final List<TrackedTask> tasks = [];
  List<StoragePool> storages = [];
  List<RecentServerTask> serverTasks = [];
  _InventoryWindowLifetime? _backupTaskWindowLifetime;
  _AcceptedServerTaskWindow? _acceptedServerTaskWindow;
  List<ForegroundThresholdAlertRule> thresholdAlertRules = [];
  final ForegroundThresholdAlertEngine _thresholdAlertEngine =
      ForegroundThresholdAlertEngine();
  List<CockpitIncident> _retainedServerTaskIncidents =
      const <CockpitIncident>[];
  final IncidentTriageLedger _incidentTriage = IncidentTriageLedger();
  List<IncidentHistoryEntry> incidentHistory = const <IncidentHistoryEntry>[];
  bool _historyHandoffReadable = false;
  ForegroundReadSession? get incidentHistoryHandoffSession =>
      _historyHandoffReadable && !refreshing ? _foregroundReadSession : null;
  ForegroundNotificationPolicy foregroundNotificationPolicy =
      const ForegroundNotificationPolicy();
  IncidentNotificationLockScreenPrivacy notificationLockScreenPrivacy =
      IncidentNotificationLockScreenPrivacy.hidden;
  DateTime? _lastForegroundNotificationAt;
  DateTime? incidentNotificationMaintenanceUntil;
  bool _notificationDeliveryInFlight = false;

  bool get incidentNotificationMaintenanceActive => isIncidentMaintenanceActive(
    incidentNotificationMaintenanceUntil,
    DateTime.now(),
  );
  IncidentNavigationRequest? _incidentCenterNavigationRequest;

  void requestIncidentCenter([
    IncidentNavigationRequest request = const IncidentNavigationRequest(),
  ]) {
    if (_disposed) return;
    _incidentCenterNavigationRequest = request;
    _notify();
  }

  IncidentNavigationRequest? takeIncidentCenterNavigationRequest() {
    final request = _incidentCenterNavigationRequest;
    _incidentCenterNavigationRequest = null;
    return request;
  }

  Future<IncidentNotificationFocus?> resolveIncidentNavigationTarget(
    String targetHash,
  ) async {
    final session = incidentReviewSession;
    if (session == null) return null;
    final records = {
      for (final record in currentIncidentTriage) record.incident.key: record,
    };
    final candidates = <IncidentNavigationCandidate>[];
    final offered = <String, IncidentTriageRecord>{};
    for (final incident in incidents.take(maxIncidentNavigationCandidates)) {
      final identity = switch (incident.source) {
        CockpitIncidentSource.node => incident.node,
        CockpitIncidentSource.task => incident.taskUpid,
        CockpitIncidentSource.rule => incident.ruleId,
      };
      final record = records[incident.key];
      if (identity == null || identity.trim().isEmpty || record == null) {
        continue;
      }
      offered[incident.key] = record;
      candidates.add(
        IncidentNavigationCandidate(
          key: incident.key,
          source: incident.source.name,
          identity: identity,
        ),
      );
    }
    if (candidates.isEmpty) return null;
    final matched = await _incidentNavigationTargetResolver
        .resolveIncidentTarget(
          profileId: session.profileId,
          targetHash: targetHash,
          candidates: candidates,
        );
    final record = offered[matched];
    if (incidentReviewSession != session ||
        record == null ||
        !currentIncidentTriage.any(
          (current) =>
              current.incident.key == matched &&
              _incidentTriage.isCurrentOccurrence(record),
        )) {
      return null;
    }
    return (session: session, occurrence: record);
  }

  List<CockpitIncident> get incidents => buildCockpitIncidents(
    inventory: inventory,
    serverTasks: serverTasks,
    sessionTasks: tasks,
    retainedTaskIncidents: _retainedServerTaskIncidents,
    foregroundRuleIncidents: _thresholdAlertEngine.incidents,
  );

  List<IncidentTriageRecord> get currentIncidentTriage {
    final observed = incidents;
    _incidentTriage.observe(observed);
    final visibleKeys = observed.map((incident) => incident.key).toSet();
    return List<IncidentTriageRecord>.unmodifiable(
      _incidentTriage.current.where(
        (record) => visibleKeys.contains(record.incident.key),
      ),
    );
  }

  List<IncidentTriageRecord> get earlierIncidentTriage =>
      _incidentTriage.earlier;

  IncidentReviewSession? get incidentReviewSession {
    final profile = active;
    if (_disposed || !_foreground || profile == null) return null;
    return (
      profileId: profile.id,
      generation: _generation,
      foregroundEpoch: _foregroundEpoch,
      networkEpoch: _networkEpoch,
      authEpoch: _offlineAuthEpoch,
    );
  }

  /// Acknowledgement is a session-local annotation, never remediation.
  bool setIncidentAcknowledged(
    IncidentTriageRecord selected,
    bool acknowledged, {
    required IncidentReviewSession expectedSession,
  }) {
    if (incidentReviewSession != expectedSession) return false;
    final visible = currentIncidentTriage.any(
      (record) =>
          record.incident.key == selected.incident.key &&
          record.isAcknowledged == selected.isAcknowledged,
    );
    if (!visible || !_incidentTriage.isCurrentOccurrence(selected)) {
      return false;
    }
    final changed = _incidentTriage.setAcknowledged(
      selected.incident.key,
      acknowledged,
    );
    if (changed) {
      _captureIncidentHistory(complete: false);
      _notify();
    }
    return changed;
  }

  /// Recheck the session and selected occurrences after UI confirmation.
  int acknowledgeIncidents(
    Iterable<IncidentTriageRecord> selected, {
    required IncidentReviewSession expectedSession,
  }) {
    if (incidentReviewSession != expectedSession) return 0;
    final visible = currentIncidentTriage
        .map((record) => record.incident.key)
        .toSet();
    final changed = _incidentTriage.acknowledgeCurrentKeys(
      selected
          .where(
            (record) =>
                visible.contains(record.incident.key) &&
                _incidentTriage.isCurrentOccurrence(record),
          )
          .map((record) => record.incident.key),
    );
    if (changed > 0) {
      _captureIncidentHistory(complete: false);
      _notify();
    }
    return changed;
  }

  List<IncidentHistoryEntry> _captureIncidentHistory({
    required bool complete,
    DateTime? observedAt,
    Map<String, DateTime> scheduledObservations = const <String, DateTime>{},
  }) {
    final profile = active;
    if (_disposed || profile == null) return const <IncidentHistoryEntry>[];
    final previousIds = incidentHistory
        .map((entry) => entry.occurrenceId)
        .toSet();
    incidentHistory = reconcileIncidentHistory(
      incidentHistory,
      _incidentTriage.current,
      complete: complete,
      now: observedAt,
      scheduledObservations: scheduledObservations,
    );
    unawaited(_persistIncidentHistory(profile.id, incidentHistory));
    return List<IncidentHistoryEntry>.unmodifiable(
      incidentHistory.where(
        (entry) => entry.isOpen && !previousIds.contains(entry.occurrenceId),
      ),
    );
  }

  Future<Map<String, DateTime>> _scheduledIncidentEvidence({
    required String profileId,
    required int generation,
    required List<CockpitIncident> observed,
  }) async {
    final scheduler = _backgroundCheckScheduler;
    if (scheduler is AndroidBackgroundCheckScheduler && !Platform.isAndroid) {
      return const <String, DateTime>{};
    }
    if (scheduler is! IncidentCorrelationBackgroundCheckScheduler ||
        observed.isEmpty) {
      return const <String, DateTime>{};
    }
    final correlationScheduler =
        scheduler as IncidentCorrelationBackgroundCheckScheduler;
    try {
      final matches = await correlationScheduler.correlateIncidents(
        profileId,
        observed,
      );
      if (_disposed || active?.id != profileId || generation != _generation) {
        return const <String, DateTime>{};
      }
      final requestedKeys = observed.map((incident) => incident.key).toSet();
      final currentKeys = incidents.map((incident) => incident.key).toSet();
      return Map<String, DateTime>.unmodifiable({
        for (final entry in matches.entries)
          if (requestedKeys.contains(entry.key) &&
              currentKeys.contains(entry.key))
            entry.key: entry.value,
      });
    } catch (_) {
      // Scheduled correlation is local historical context only. Failure cannot
      // alter current health, history closure, notifications or authorization.
      return const <String, DateTime>{};
    }
  }

  Future<void> _maybeDeliverForegroundIncidentNotification(
    List<IncidentHistoryEntry> newOccurrences, {
    required String profileId,
    required int generation,
  }) async {
    if (_disposed ||
        !_foreground ||
        newOccurrences.isEmpty ||
        active?.id != profileId ||
        generation != _generation ||
        _notificationDeliveryInFlight) {
      return;
    }
    final policy = foregroundNotificationPolicy;
    final now = DateTime.now();
    if (isIncidentMaintenanceActive(
      incidentNotificationMaintenanceUntil,
      now,
    )) {
      return;
    }
    if (!policy.canDeliverAt(
      now,
      lastDeliveredAt: _lastForegroundNotificationAt,
    )) {
      return;
    }

    String? targetIncidentKey;
    if (newOccurrences.length == 1) {
      final fingerprint = newOccurrences.single.fingerprint;
      final matches = incidents
          .take(maxIncidentNavigationCandidates)
          .where(
            (incident) => incidentHistoryFingerprint(incident) == fingerprint,
          )
          .toList(growable: false);
      if (matches.length == 1) {
        targetIncidentKey = matches.single.key;
      }
    }

    _notificationDeliveryInFlight = true;
    try {
      final shown = await _incidentNotifier.showIncidentSummary(
        critical: newOccurrences.any(
          (entry) => entry.severity == CockpitIncidentSeverity.critical,
        ),
        profileId: profileId,
        cooldownMinutes: policy.cooldownMinutes,
        incidentKey: targetIncidentKey,
      );
      if (!shown) return;
      final deliveredAt = now.toUtc();
      try {
        await repository.saveLastForegroundNotificationAt(
          profileId,
          deliveredAt,
        );
      } catch (_) {
        // Notification state is best-effort local metadata only.
      }
      if (!_disposed && active?.id == profileId && generation == _generation) {
        _lastForegroundNotificationAt = deliveredAt;
      }
    } catch (_) {
      // Delivery failure cannot change health, history or authorization.
    } finally {
      _notificationDeliveryInFlight = false;
    }
  }

  Future<void> _persistIncidentHistory(
    String profileId,
    List<IncidentHistoryEntry> entries,
  ) async {
    try {
      await repository.saveIncidentHistory(profileId, entries);
    } catch (_) {
      // History is operator context only. A local persistence failure must not
      // alter current health, task outcomes, authorization or write safety.
    }
  }

  Set<String> _favoriteGuests = const {};
  Set<String> get favoriteGuests => _favoriteGuests;
  Set<String> _favoriteNodes = const {};
  Set<String> get favoriteNodes => _favoriteNodes;
  List<SavedGuestView> guestSavedViews = [];
  String? storageMessage;
  String? serverTaskMessage;
  String? inventoryWarning;
  String? message;
  bool initialized = false;
  bool refreshing = false;
  bool connecting = false;
  AppThemePreference themePreference = AppThemePreference.system;
  AutoRefreshPreference autoRefreshPreference = AutoRefreshPreference.off;
  bool showNodeMetrics = true;
  bool highContrast = false;
  bool reduceMotion = false;
  DeviceNetworkState deviceNetworkState = DeviceNetworkState.unknown;

  PveGateway? _gateway;
  bool _gatewayValidated = false;
  bool _coldTransportRetry = false;

  bool get validatingConnection => _gateway != null && !_gatewayValidated;
  bool get canRetryConnection =>
      !_disposed &&
      active != null &&
      deviceNetworkState != DeviceNetworkState.unavailable &&
      _gateway == null &&
      _coldTransportRetry;
  bool get canRefreshManually =>
      !_disposed &&
      deviceNetworkState != DeviceNetworkState.unavailable &&
      (_gatewayValidated || canRetryConnection);

  int _generation = 0;
  int _networkEpoch = 0;
  int _inventoryRevision = 0;
  Timer? _pollTimer;
  Timer? _autoRefreshTimer;
  Timer? _inventoryExpiryTimer;
  Timer? _backupTaskWindowExpiryTimer;
  Timer? _offlineCacheExpiryTimer;
  int? _pollingGeneration;
  bool _foreground = true;
  int _foregroundEpoch = 0;
  bool _disposed = false;
  bool _requiresRecovery = false;
  Future<void>? _refreshFuture;

  // A guest is single-flight across preflight, submission and UPID completion.
  // Unknown outcomes remain blocked for this connection session.
  final Set<String> _pendingGuestOperations = {};
  final Set<String> _uncertainGuestOperations = {};
  final Map<String, Set<String>> _taskTargets = {};
  final _powerActionTargets = <String, _PowerActionTarget>{};
  final _reconcilingPowerTasks = <String>{};
  final _haMigrationDestinations = <String, _HaMigrationDestination>{};
  final Set<String> _deletingProfiles = {};

  /// Identifies the active connection session, even across reconnects.
  int get connectionGeneration => _generation;

  // Only a storage read started and completed in the same foreground
  // observation can supply node comparison evidence.
  _InventoryWindowLifetime? _storageComparisonLifetime;
  String? _storageComparisonCoverage;
  _InventoryObservation? _storageObservation;
  List<StoragePool>? _observedStorageRows;

  _InventoryObservation get _currentInventoryObservation => (
    generation: _generation,
    revision: _inventoryRevision,
    networkEpoch: _networkEpoch,
    authEpoch: _offlineAuthEpoch,
  );

  bool _isCurrentInventoryObservation(_InventoryObservation observation) =>
      !_disposed && observation == _currentInventoryObservation;

  bool get _hasCurrentStorageRows =>
      _storageObservation == _currentInventoryObservation &&
      identical(storages, _observedStorageRows);

  bool get hasCurrentCapacityStorage =>
      isInventoryFresh &&
      !refreshing &&
      storageMessage == null &&
      _hasCurrentStorageRows;

  StorageNodeComparisonScope? storageNodeComparisonScope({
    required String profileId,
    required int generation,
    required StoragePool anchor,
  }) {
    final session = _foregroundReadSession;
    final lifetime = _storageComparisonLifetime;
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        lifetime == null ||
        _comparisonRemaining(lifetime) == null) {
      return null;
    }
    final report = StorageNodeComparison.evaluate(
      anchor: anchor,
      nodes: lifetime.inventory.nodes,
      pools: storages,
      partial:
          _storageComparisonCoverage != null ||
          storageMessage != null ||
          inventoryWarning != null,
    );
    return report == null
        ? null
        : StorageNodeComparisonScope._(
            report,
            _storageComparisonCoverage,
            inventoryWarning != null,
            lifetime,
            session,
          );
  }

  Duration? _comparisonRemaining(_InventoryWindowLifetime lifetime) {
    if (refreshing ||
        !isInventoryFresh ||
        !_hasCurrentStorageRows ||
        !identical(_storageComparisonLifetime, lifetime) ||
        !identical(inventory, lifetime.inventory)) {
      return null;
    }
    return lifetime.remaining(_inventoryClock(), _inventoryFreshFor);
  }

  Duration? storageComparisonRemaining(StorageNodeComparisonScope scope) =>
      scope._session == _foregroundReadSession
      ? _comparisonRemaining(scope._lifetime)
      : null;

  // Navigation shortcuts are memory-only references into one foreground
  // inventory, never identifiers that can be rebound to a later snapshot.
  final _recentResources = <Object>[];
  RecentResourceScope? _recentScope;

  // A regular refresh can keep the search field, but only the complete
  // observation below can supply rows or authorize a detail shortcut.
  ForegroundReadSession? get resourceSearchSession => _foregroundReadSession;

  RecentResourceScope? get recentResourceScope {
    final session = _foregroundReadSession;
    if (session == null ||
        !isInventoryFresh ||
        refreshing ||
        inventoryWarning != null) {
      return null;
    }
    return (session: session, revision: _inventoryRevision);
  }

  /// Time left on the original, foreground-adopted inventory. Opening a
  /// placement review never starts a new observation window or reads PVE.
  Duration? guestPlacementRemaining(
    RecentResourceScope scope,
    Inventory snapshot,
  ) {
    final lifetime = _foregroundEvidenceLifetime;
    if (recentResourceScope != scope ||
        lifetime == null ||
        !identical(inventory, snapshot) ||
        !identical(lifetime.inventory, snapshot)) {
      return null;
    }
    return lifetime.remaining(_inventoryClock(), _inventoryFreshFor);
  }

  bool containsCurrentResource(Object target) {
    final snapshot = inventory;
    if (snapshot == null) return false;
    final Iterable<Object> matches = switch (target) {
      Node node => snapshot.nodes.where((row) => row.name == node.name),
      Guest guest => snapshot.guests.where((row) => row.vmid == guest.vmid),
      StoragePool pool when hasCurrentCapacityStorage => storages.where(
        (row) => row.node == pool.node && row.id == pool.id,
      ),
      _ => const [],
    };
    final rows = matches.iterator;
    return rows.moveNext() &&
        identical(rows.current, target) &&
        !rows.moveNext();
  }

  List<Object> get recentResources {
    if (_recentScope == null || _recentScope != recentResourceScope) {
      return const [];
    }
    return List.unmodifiable(_recentResources.where(containsCurrentResource));
  }

  void rememberResource(RecentResourceScope scope, Object target) {
    if (scope != recentResourceScope || !containsCurrentResource(target)) {
      return;
    }
    if (scope != _recentScope) _recentResources.clear();
    _recentScope = scope;
    if (_recentResources.isNotEmpty &&
        identical(_recentResources.first, target)) {
      return;
    }
    _recentResources.removeWhere((row) => identical(row, target));
    _recentResources.insert(0, target);
    if (_recentResources.length > 3) _recentResources.removeLast();
    _notify();
  }

  BackupDestinationReport? inspectBackupDestination(
    BackupScheduleSession session,
    BackupSchedule job,
  ) {
    if (backupScheduleSession != session) return null;
    final current = !refreshing && isInventoryFresh && _hasCurrentStorageRows;
    return BackupDestinationReport.evaluate(
      job,
      currentStorage: current ? storages : null,
      observationIncomplete: storageMessage != null || inventoryWarning != null,
    );
  }

  ReadConnectionSession? get _validatedReadSession {
    final profileId = active?.id;
    final configuration = _offlineCacheScope;
    if (_disposed ||
        !_gatewayValidated ||
        _awaitingExplicitCredentialRefresh != null ||
        _requiresRecovery ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        _authRejectedGeneration == _generation ||
        profileId == null ||
        configuration == null ||
        !identical(configuration, repository.offlineCacheScope(profileId))) {
      return null;
    }
    return (
      profileId: profileId,
      generation: _generation,
      networkEpoch: _networkEpoch,
      authEpoch: _offlineAuthEpoch,
      configuration: configuration,
    );
  }

  ConnectionAuditSession? get connectionAuditSession =>
      _gateway is PathPermissionGateway ? _foregroundReadSession : null;

  ForegroundReadSession? get _foregroundReadSession {
    if (!_foreground) return null;
    final connection = _validatedReadSession;
    return connection == null
        ? null
        : (connection: connection, foregroundEpoch: _foregroundEpoch);
  }

  ClusterObservationSession? get clusterStatusSession =>
      _gateway is ClusterStatusGateway ? _foregroundReadSession : null;

  Future<ClusterStatusObservation?> inspectClusterStatus(
    ClusterObservationSession session,
  ) async {
    final gateway = _gateway;
    if (gateway is! ClusterStatusGateway || clusterStatusSession != session) {
      return null;
    }
    try {
      final result = await (gateway as ClusterStatusGateway).clusterStatus();
      return clusterStatusSession == session ? result : null;
    } on PveFailure catch (error) {
      if (clusterStatusSession != session) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          session.connection.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  ClusterObservationSession? get replicationConfigurationSession =>
      _gateway is ReplicationConfigurationGateway
      ? _foregroundReadSession
      : null;

  Future<ReplicationConfiguration?> inspectReplicationConfiguration(
    ClusterObservationSession session,
  ) async {
    final gateway = _gateway;
    if (gateway is! ReplicationConfigurationGateway ||
        replicationConfigurationSession != session) {
      return null;
    }
    try {
      final result = await (gateway as ReplicationConfigurationGateway)
          .replicationConfiguration();
      return replicationConfigurationSession == session ? result : null;
    } on PveFailure catch (error) {
      if (replicationConfigurationSession != session) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          session.connection.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  ClusterObservationSession? get haStatusSession =>
      _gateway is HaStatusGateway ? _foregroundReadSession : null;

  // Receiving ordinary inventory is allowed across background transitions. It
  // can only participate in the HA comparison if its request began and ended
  // in this exact foreground session. A weak reference does not retain rows.
  _HaLocationRead? _haLocationInventory;

  Inventory? haLocationInventory(ClusterObservationSession session) {
    final snapshot = inventory;
    return snapshot != null && haLocationReadWindow(session, snapshot) != null
        ? snapshot
        : null;
  }

  ({DateTime now, Duration remaining})? haLocationReadWindow(
    ClusterObservationSession session,
    Inventory snapshot,
  ) {
    final evidence = _haLocationInventory;
    if (evidence == null ||
        evidence.session != session ||
        haStatusSession != session ||
        evidence.revision != _inventoryRevision ||
        refreshing ||
        inventoryWarning != null ||
        !identical(inventory, snapshot) ||
        !identical(snapshot, evidence.ref.target)) {
      return null;
    }
    final now = _inventoryClock();
    final initialAge = evidence.at.difference(snapshot.fetchedAt);
    if (initialAge.isNegative || now.isBefore(evidence.at)) {
      _haLocationInventory = null;
      return null;
    }
    final wall = now.difference(snapshot.fetchedAt),
        elapsed = initialAge + evidence.elapsed.elapsed;
    final age = wall > elapsed ? wall : elapsed;
    if (age >= _inventoryFreshFor) {
      _haLocationInventory = null;
      return null;
    }
    if (!isInventoryFresh) return null;
    return (now: now.toUtc(), remaining: _inventoryFreshFor - age);
  }

  Future<HaStatusObservation?> inspectHaStatus(
    ClusterObservationSession session,
  ) async {
    final gateway = _gateway;
    if (gateway is! HaStatusGateway || haStatusSession != session) {
      return null;
    }
    try {
      final result = await (gateway as HaStatusGateway).haStatus();
      return haStatusSession == session ? result : null;
    } on PveFailure catch (error) {
      if (haStatusSession != session) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          session.connection.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  ClusterObservationSession? get cephStatusSession =>
      _gateway is CephStatusGateway ? _foregroundReadSession : null;

  Future<CephStatusObservation?> inspectCephStatus(
    ClusterObservationSession session,
  ) async {
    final gateway = _gateway;
    if (gateway is! CephStatusGateway || cephStatusSession != session) {
      return null;
    }
    try {
      final result = await (gateway as CephStatusGateway).cephStatus();
      return cephStatusSession == session ? result : null;
    } on PveFailure catch (error) {
      if (cephStatusSession != session) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          session.connection.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  ClusterObservationSession? get sdnInventorySession =>
      _gateway is SdnInventoryGateway ? _foregroundReadSession : null;

  Future<SdnInventoryList?> inspectSdnInventoryList(
    ClusterObservationSession session,
    SdnListKind kind, {
    SdnViewMode mode = SdnViewMode.running,
  }) async {
    final gateway = _gateway;
    if (gateway is! SdnInventoryGateway || sdnInventorySession != session) {
      return null;
    }
    try {
      final result = await (gateway as SdnInventoryGateway).sdnInventoryList(
        kind,
        mode: mode,
      );
      return sdnInventorySession == session ? result : null;
    } on PveFailure catch (error) {
      if (sdnInventorySession != session) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          session.connection.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  MaintenanceReviewScope? maintenanceReviewScope(String node) {
    final session = _foregroundReadSession;
    final snapshot = inventory;
    if (session == null ||
        snapshot == null ||
        refreshing ||
        !isInventoryFresh ||
        inventoryWarning != null ||
        node.isEmpty ||
        node != node.trim() ||
        (_gateway is! ClusterStatusGateway && _gateway is! HaStatusGateway)) {
      return null;
    }
    final matches = snapshot.nodes
        .where((candidate) => candidate.name.trim() == node)
        .take(2)
        .toList();
    return matches.length == 1 && matches.single.name == node
        ? (session: session, inventory: snapshot, node: node)
        : null;
  }

  /// Same-foreground inventory adoption and the separately accepted storage
  /// roster. A late supplemental response cannot renew the inventory deadline.
  DateTime? maintenanceBackupReadTime(MaintenanceReviewScope scope) {
    final lifetime = _foregroundEvidenceLifetime;
    if (lifetime == null ||
        !identical(lifetime.inventory, scope.inventory) ||
        scope.session != _foregroundReadSession ||
        _maintenanceBackupClockInvalid) {
      return null;
    }
    final now = _inventoryClock().toUtc();
    final last = _maintenanceBackupLastAt;
    if (lifetime.remaining(now, _inventoryFreshFor) == null ||
        (last != null && now.isBefore(last))) {
      // A later wall-clock correction must not revive the same observation.
      _maintenanceBackupClockInvalid = true;
      return null;
    }
    final storageLifetime = _storageComparisonLifetime;
    if (maintenanceReviewScope(scope.node) != scope ||
        storageLifetime == null ||
        _comparisonRemaining(storageLifetime) == null ||
        scope.inventory.malformedGuestRecords != 0 ||
        !scope.inventory.haLocationIdentitiesConsistent ||
        scope.inventory.guests.length > 10000 ||
        scope.inventory.nodes.length > 1024 ||
        storages.length > 4096) {
      return null;
    }
    _maintenanceBackupLastAt = now;
    return now;
  }

  ({int running, int stopped, int other, DateTime observedAt})?
  maintenanceWorkloads(MaintenanceReviewScope scope) {
    if (maintenanceReviewScope(scope.node) != scope) return null;
    final snapshot = scope.inventory;
    var running = 0;
    var stopped = 0;
    var other = 0;
    for (final guest in snapshot.guests) {
      if (guest.node != scope.node || guest.isTemplate) continue;
      switch (guest.status) {
        case 'running':
          running++;
        case 'stopped':
          stopped++;
        default:
          other++;
      }
    }
    return (
      running: running,
      stopped: stopped,
      other: other,
      observedAt: snapshot.fetchedAt,
    );
  }

  NodeObservationScope? cephInventoryScope(String node) =>
      _nodeObservationScope(
        node,
        supported:
            _gateway is CephInventoryGateway && CephInventory.isNodeName(node),
      );

  NodeObservationScope? nodeServicesScope(String node) => _nodeObservationScope(
    node,
    supported: _gateway is NodeServicesGateway && NodeServices.isNodeName(node),
  );

  /// Acceptance time for the exact, explicitly read service list. The
  /// original foreground inventory deadline is not extended by a reload.
  DateTime? nodeServicesComparisonTime(NodeObservationScope scope) {
    final lifetime = _foregroundEvidenceLifetime;
    if (lifetime == null ||
        _nodeServicesClockInvalid ||
        !identical(lifetime.inventory, scope.observation)) {
      return null;
    }
    final now = _inventoryClock().toUtc();
    final last = _nodeServicesLastAt;
    if (lifetime.remaining(now, _inventoryFreshFor) == null ||
        (last != null && now.isBefore(last))) {
      _nodeServicesClockInvalid = true;
      return null;
    }
    final snapshot = scope.observation;
    if (!Node.isExactTargetName(scope.node) ||
        nodeServicesScope(scope.node) != scope ||
        !snapshot.haLocationIdentitiesConsistent ||
        snapshot.malformedGuestRecords != 0 ||
        snapshot.nodes.length > 1024 ||
        snapshot.nodes
                .where(
                  (n) =>
                      n.name.trim().toLowerCase() == scope.node.toLowerCase(),
                )
                .take(2)
                .length !=
            1) {
      return null;
    }
    _nodeServicesLastAt = now;
    return now;
  }

  NodeObservationScope? nodeCertificatesScope(String node) =>
      _nodeObservationScope(
        node,
        supported:
            _gateway is NodeCertificatesGateway &&
            NodeCertificates.isNodeName(node),
      );

  /// Stamp only an unambiguous node's stored-certificate review. The existing
  /// inventory's one-shot deadline, not the certificate GET, owns its lifetime.
  DateTime? nodeCertificateReviewTime(NodeObservationScope scope) {
    final lifetime = _foregroundEvidenceLifetime;
    final snapshot = scope.observation;
    if (lifetime == null ||
        _certificateClockInvalid ||
        !identical(lifetime.inventory, snapshot) ||
        !Node.isExactTargetName(scope.node) ||
        !snapshot.haLocationIdentitiesConsistent ||
        snapshot.malformedGuestRecords != 0 ||
        snapshot.nodes.length > 1024 ||
        nodeCertificatesScope(scope.node) != scope) {
      return null;
    }
    final names = <String>{};
    for (final row in snapshot.nodes) {
      if (!Node.isExactTargetName(row.name) ||
          !names.add(row.name.toLowerCase())) {
        return null;
      }
    }
    final now = _inventoryClock().toUtc();
    final last = _certificateLastAt;
    if (lifetime.remaining(now, _inventoryFreshFor) == null ||
        (last != null && now.isBefore(last))) {
      _certificateClockInvalid = true;
      return null;
    }
    _certificateLastAt = now;
    return now;
  }

  NodeObservationScope? nodeDisksScope(String node) {
    final scope = _nodeObservationScope(
      node,
      supported: _gateway is NodeDisksGateway && NodeDisks.isNodeName(node),
    );
    // The ordinary scope already requires one exact online match. Refuse
    // malformed peers that would dispute its identity after trimming.
    final matches = scope?.observation.nodes
        .where((item) => item.name.trim() == node)
        .take(2);
    return matches?.length == 1 ? scope : null;
  }

  NodeObservationScope? nodeInterfacesScope(String node) =>
      _nodeObservationScope(
        node,
        supported:
            _gateway is NodeInterfacesGateway &&
            NodeInterfaces.isNodeName(node),
      );

  NodeObservationScope? nodeFirewallScope(String node) => _nodeObservationScope(
    node,
    supported: _gateway is NodeFirewallGateway && NodeFirewall.isNodeName(node),
  );

  NodeObservationScope? nodeClockScope(String node) => _nodeObservationScope(
    node,
    supported: _gateway is NodeClockGateway && NodeClock.isNodeName(node),
  );

  NodeObservationScope? nodeVersionsScope(String node) => _nodeObservationScope(
    node,
    supported: _gateway is NodeVersionsGateway && NodeVersions.isNodeName(node),
  );

  /// Acceptance time for an explicit two-node comparison only. Uses the
  /// original foreground inventory adoption deadline, never a new read timer.
  DateTime? nodeVersionsComparisonTime(NodeObservationScope scope) {
    final lifetime = _foregroundEvidenceLifetime;
    if (lifetime == null ||
        _nodeVersionsClockInvalid ||
        !identical(lifetime.inventory, scope.observation)) {
      return null;
    }
    final now = _inventoryClock().toUtc();
    final last = _nodeVersionsLastAt;
    if (lifetime.remaining(now, _inventoryFreshFor) == null ||
        (last != null && now.isBefore(last))) {
      _nodeVersionsClockInvalid = true;
      return null;
    }
    if (nodeVersionsScope(scope.node) != scope) return null;
    _nodeVersionsLastAt = now;
    return now;
  }

  NodeObservationScope? _nodeObservationScope(
    String node, {
    required bool supported,
  }) {
    if (!_foreground || refreshing) return null;
    final session = _nodeReadSession(node, supported: supported);
    return session == null
        ? null
        : (
            session: session,
            observation: inventory!,
            node: node,
            foregroundEpoch: _foregroundEpoch,
          );
  }

  Future<T?> _inspectNodeObservation<T>(
    NodeObservationScope scope, {
    required NodeObservationScope? Function(String node) currentScope,
    required Future<T> Function() read,
  }) async {
    bool current() => currentScope(scope.node) == scope;
    if (!current()) return null;
    try {
      final result = await read();
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.session.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  Future<CephInventory<CephPool>?> inspectCephPools(
    NodeObservationScope scope,
  ) => _inspectNodeObservation(
    scope,
    currentScope: cephInventoryScope,
    read: () => (_gateway as CephInventoryGateway).cephPools(scope.node),
  );

  Future<CephInventory<CephOsd>?> inspectCephOsds(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: cephInventoryScope,
        read: () => (_gateway as CephInventoryGateway).cephOsds(scope.node),
      );

  Future<NodeServices?> inspectNodeServices(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: nodeServicesScope,
        read: () => (_gateway as NodeServicesGateway).nodeServices(scope.node),
      );

  Future<NodeCertificates?> inspectNodeCertificates(
    NodeObservationScope scope,
  ) => _inspectNodeObservation(
    scope,
    currentScope: nodeCertificatesScope,
    read: () =>
        (_gateway as NodeCertificatesGateway).nodeCertificates(scope.node),
  );

  Future<NodeDisks?> inspectNodeDisks(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: nodeDisksScope,
        read: () => (_gateway as NodeDisksGateway).nodeDisks(scope.node),
      );

  Future<NodeInterfaces?> inspectNodeInterfaces(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: nodeInterfacesScope,
        read: () =>
            (_gateway as NodeInterfacesGateway).nodeInterfaces(scope.node),
      );

  bool canInspectDatacenterFirewall(NodeObservationScope scope) =>
      _gateway is DatacenterFirewallGateway &&
      nodeFirewallScope(scope.node) == scope;

  Future<DatacenterFirewall?> inspectDatacenterFirewall(
    NodeObservationScope scope,
  ) => _inspectNodeObservation(
    scope,
    currentScope: (_) => canInspectDatacenterFirewall(scope) ? scope : null,
    read: () => (_gateway as DatacenterFirewallGateway).datacenterFirewall(),
  );

  bool _canInspectFirewallRules(NodeObservationScope scope) =>
      Node.canFavoriteName(scope.node) &&
      supportsFirewallRulesVersion(active?.lastServerVersion) &&
      nodeFirewallScope(scope.node) == scope;

  bool canInspectNodeFirewallRules(NodeObservationScope scope) =>
      _gateway is NodeFirewallRulesGateway && _canInspectFirewallRules(scope);

  bool canInspectDatacenterFirewallRules(NodeObservationScope scope) =>
      _gateway is DatacenterFirewallRulesGateway &&
      _canInspectFirewallRules(scope);

  Future<FirewallRules?> inspectNodeFirewallRules(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: (_) => canInspectNodeFirewallRules(scope) ? scope : null,
        read: () => (_gateway as NodeFirewallRulesGateway).nodeFirewallRules(
          scope.node,
        ),
      );

  Future<FirewallRules?> inspectDatacenterFirewallRules(
    NodeObservationScope scope,
  ) => _inspectNodeObservation(
    scope,
    currentScope: (_) =>
        canInspectDatacenterFirewallRules(scope) ? scope : null,
    read: () =>
        (_gateway as DatacenterFirewallRulesGateway).datacenterFirewallRules(),
  );

  Future<NodeFirewall?> inspectNodeFirewall(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: nodeFirewallScope,
        read: () => (_gateway as NodeFirewallGateway).nodeFirewall(scope.node),
      );

  Future<NodeClock?> inspectNodeClock(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: nodeClockScope,
        read: () => (_gateway as NodeClockGateway).nodeClock(scope.node),
      );

  Future<NodeVersions?> inspectNodeVersions(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: nodeVersionsScope,
        read: () => (_gateway as NodeVersionsGateway).nodeVersions(scope.node),
      );

  NodeObservationScope? zfsPoolScope(String node) => _nodeObservationScope(
    node,
    supported: _gateway is ZfsPoolGateway && ZfsPoolList.isNodeName(node),
  );

  ReadConnectionSession? _nodeReadSession(
    String node, {
    required bool supported,
  }) {
    final session = _validatedReadSession;
    if (session == null ||
        !supported ||
        !isInventoryFresh ||
        inventoryWarning != null) {
      return null;
    }
    final matches = inventory!.nodes
        .where((candidate) => candidate.name == node)
        .take(2)
        .toList();
    return matches.length == 1 && matches.single.status == 'online'
        ? session
        : null;
  }

  Future<ZfsPoolList?> inspectZfsPools(NodeObservationScope scope) =>
      _inspectNodeObservation(
        scope,
        currentScope: zfsPoolScope,
        read: () => (_gateway as ZfsPoolGateway).zfsPools(scope.node),
      );

  ConnectionAuditTargets connectionAuditTargets(
    ConnectionAuditSession session,
  ) {
    final current =
        connectionAuditSession == session && !refreshing && isInventoryFresh;
    final storageCurrent = current && _hasCurrentStorageRows;
    return ConnectionAuditTargets(
      nodes: current ? inventory!.nodes.map((node) => node.name) : const [],
      storages: storageCurrent
          ? storages.map((storage) => storage.id)
          : const [],
    );
  }

  Future<GuestPermissionSnapshot?> inspectConnectionAudit(
    ConnectionAuditSession session,
    ConnectionAuditTarget target,
  ) async {
    final gateway = _gateway;
    final observation = inventory;
    final storageRows = storages;
    bool current() =>
        connectionAuditSession == session &&
        (target.kind == ConnectionAuditKind.cluster ||
            (identical(observation, inventory) &&
                (target.kind != ConnectionAuditKind.storage ||
                    identical(storageRows, storages)) &&
                connectionAuditTargets(session).contains(target)));
    if (gateway is! PathPermissionGateway || !current()) return null;
    try {
      final result = await (gateway as PathPermissionGateway)
          .permissionsForPath(target.path);
      return current() ? result : null;
    } on PveFailure catch (failure) {
      if (!current()) return null;
      if (failure.status == 401) {
        await _recordAuthenticatedReadLoss(
          session.connection.generation,
          failure.message,
        );
        return null;
      }
      rethrow;
    }
  }

  BackupScheduleSession? get backupScheduleSession {
    if (!_foreground || _gateway is! BackupScheduleGateway || message != null) {
      return null;
    }
    final connection = _validatedReadSession;
    return connection == null
        ? null
        : (connection: connection, foregroundEpoch: _foregroundEpoch);
  }

  Future<BackupScheduleInventory?> inspectBackupSchedules(
    BackupScheduleSession session,
  ) => _readBackupSchedule(session, (gateway) => gateway.backupSchedules());

  Future<BackupScheduleCoverage?> inspectBackupScheduleCoverage(
    BackupScheduleSession session,
    BackupSchedule job,
  ) => _readBackupSchedule(
    session,
    (gateway) => gateway.backupScheduleCoverage(job),
  );

  Future<BackupJobGapReport?> inspectBackupJobGaps(
    BackupScheduleSession session,
  ) => _readBackupSchedule(session, (gateway) => gateway.backupJobGaps());

  Future<T?> _readBackupSchedule<T>(
    BackupScheduleSession session,
    Future<T> Function(BackupScheduleGateway gateway) fetch,
  ) async {
    final gateway = _gateway;
    if (gateway is! BackupScheduleGateway || backupScheduleSession != session) {
      return null;
    }
    try {
      final result = await fetch(gateway as BackupScheduleGateway);
      return backupScheduleSession == session ? result : null;
    } on PveFailure catch (failure) {
      if (backupScheduleSession != session) return null;
      if (failure.status == 401) {
        await _recordAuthenticatedReadLoss(
          session.connection.generation,
          failure.message,
        );
        return null;
      }
      rethrow;
    }
  }

  _AcceptedServerTaskWindow? get _currentServerTaskWindow {
    final window = _acceptedServerTaskWindow;
    if (window == null) return null;
    final now = _inventoryClock();
    if (now.isBefore(window.readAt) ||
        window.lifetime.remaining(now, _inventoryFreshFor) == null) {
      // A corrected or frozen wall clock cannot renew an accepted window.
      _retireBackupTaskWindow();
      // A getter may discover the loss during build. Its expiry timer has
      // just been cancelled; redraw other open viewers after this stack.
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
      return null;
    }
    if (!_foreground ||
        refreshing ||
        !isInventoryFresh ||
        inventoryWarning != null ||
        !identical(inventory, window.inventory) ||
        !_isCurrentInventoryObservation(window.observation) ||
        window.foregroundEpoch != _foregroundEpoch ||
        !identical(serverTasks, window.history.values)) {
      return null;
    }
    return window;
  }

  void _retireBackupTaskWindow() {
    _backupTaskWindowLifetime = null;
    _acceptedServerTaskWindow = null;
    _backupTaskWindowExpiryTimer?.cancel();
    _backupTaskWindowExpiryTimer = null;
  }

  void _startBackupTaskWindowLifetime(Inventory inventory) {
    final adoptedAt = _inventoryClock();
    final lifetime = _InventoryWindowLifetime(inventory, adoptedAt);
    final remaining = lifetime.remaining(adoptedAt, _inventoryFreshFor);
    if (remaining == null) return;
    _backupTaskWindowLifetime = lifetime;
    // Set this once at inventory adoption. A late task read must never
    // cancel this deadline and give an existing inventory a new lifetime.
    _backupTaskWindowExpiryTimer = Timer(remaining, () {
      if (!identical(_backupTaskWindowLifetime, lifetime)) return;
      final wasAccepted = _acceptedServerTaskWindow != null;
      _retireBackupTaskWindow();
      if (wasAccepted) _notify();
    });
  }

  bool canOpenBackupTaskFollowup(BackupScheduleSession session) =>
      backupScheduleSession == session && _currentServerTaskWindow != null;

  BackupTaskFollowupScope? backupTaskFollowupScope(
    BackupScheduleSession session,
  ) {
    if (backupScheduleSession != session) return null;
    final window = _currentServerTaskWindow;
    if (window == null) return null;
    return BackupTaskFollowupScope._(
      session,
      BackupTaskFollowupReport.fromHistory(
        history: window.history,
        observedNodes: window.inventory.nodes,
        observedAt: window.readAt,
      ),
      window,
    );
  }

  bool isBackupTaskFollowupCurrent(BackupTaskFollowupScope scope) =>
      backupScheduleSession == scope.session &&
      identical(_currentServerTaskWindow, scope._window);

  TaskIdentity? currentBackupFollowupTask(
    BackupTaskFollowupScope scope,
    ObservedBackupWorker selected,
  ) {
    if (!isBackupTaskFollowupCurrent(scope) ||
        !scope.report.groups.any(
          (group) => identical(group.latestNonOk, selected),
        )) {
      return null;
    }
    final task = selected.reference;
    final nodes = scope._window.inventory.nodes
        .where((node) => node.name.trim() == task.node)
        .take(2);
    return nodes.length == 1 &&
            nodes.single.name == task.node &&
            nodes.single.status == 'online'
        ? task
        : null;
  }

  /// Derives a local comparison only from the current accepted observation.
  /// The generic Tasks cache can retain stale rows and is not sufficient.
  TaskTemporalContextScope? taskTemporalContextScope(
    ForegroundReadSession session, {
    required String node,
    required String upid,
  }) {
    if (taskInspectionSession != session || !Node.isExactTargetName(node)) {
      return null;
    }
    final window = _currentServerTaskWindow;
    if (window == null) return null;
    final matches = window.inventory.nodes
        .where((candidate) => candidate.name.trim() == node)
        .take(2);
    if (matches.length != 1 || matches.single.name != node) return null;
    final report = TaskTemporalContext.fromHistory(
      node: node,
      upid: upid,
      history: window.history,
      observedAt: window.readAt,
      allowDurationComparison:
          window.inventory.nodes.length <= 256 &&
          window.inventory.nodes
                  .where(
                    (candidate) =>
                        candidate.name.trim().toLowerCase() ==
                        node.toLowerCase(),
                  )
                  .take(2)
                  .length ==
              1,
    );
    return report == null
        ? null
        : TaskTemporalContextScope._(session, report, window);
  }

  bool isTaskTemporalContextCurrent(TaskTemporalContextScope scope) =>
      taskInspectionSession == scope.session &&
      identical(_currentServerTaskWindow, scope._window);

  TaskCurrentGuestScope? taskCurrentGuestScope(
    ForegroundReadSession session, {
    required String node,
    required String upid,
  }) {
    if (taskInspectionSession != session) return null;
    final window = _currentServerTaskWindow;
    if (window == null) return null;
    final candidate = TaskCurrentGuest.fromHistory(
      node: node,
      upid: upid,
      history: window.history,
      inventory: window.inventory,
      observedAt: window.readAt,
    );
    return candidate == null
        ? null
        : TaskCurrentGuestScope._(session, window, candidate);
  }

  bool isTaskCurrentGuestScopeCurrent(TaskCurrentGuestScope scope) =>
      taskInspectionSession == scope.session &&
      identical(_currentServerTaskWindow, scope._window) &&
      containsCurrentResource(scope.report.guest);

  _TimelineMarker? _timelineMarker(
    CockpitIncident incident,
    _AcceptedServerTaskWindow window,
  ) {
    final node = incident.node;
    if (node == null) return null;
    final NodeIncidentMarker marker;
    ForegroundThresholdAlertRule? rule;
    switch (incident.source) {
      case CockpitIncidentSource.task:
        // A task signal's observation may be the start, not the failure.
        return null;
      case CockpitIncidentSource.node:
        if (incident.key != 'node:$node' ||
            !incident.observedAt.isAtSameMomentAs(window.inventory.fetchedAt)) {
          return null;
        }
        marker = NodeIncidentMarker.inventoryObservation;
      case CockpitIncidentSource.rule:
        final id = incident.ruleId;
        if (id == null ||
            incident.key != 'rule:$id' ||
            incident.storageId != null ||
            incident.guestKind != null ||
            incident.guestVmid != null ||
            incident.observedAt.isAfter(window.inventory.fetchedAt)) {
          return null;
        }
        final matches = thresholdAlertRules
            .where((candidate) => candidate.id == id)
            .take(2)
            .toList(growable: false);
        if (matches.length != 1 ||
            !matches.single.enabled ||
            matches.single.node != node ||
            matches.single.metric != ForegroundThresholdMetric.nodeCpu ||
            !_thresholdAlertEngine.hasOriginalNodeCpuTrigger(
              incident,
              matches.single,
            )) {
          return null;
        }
        rule = matches.single;
        marker = NodeIncidentMarker.foregroundRuleTrigger;
    }
    final anchor = (
      node: node,
      observedAt: incident.observedAt.toUtc(),
      marker: marker,
    );
    return IncidentNodeTimeline.eligible(
          anchor: anchor,
          roster: window.inventory.nodes,
          rowCount: window.history.values.length,
          historyObservedAt: window.readAt,
        )
        ? (anchor: anchor, rule: rule)
        : null;
  }

  bool canReviewIncidentNodeTimeline(IncidentTriageRecord occurrence) {
    if (incidentDetailSession == null ||
        !_incidentTriage.isCurrentOccurrence(occurrence)) {
      return false;
    }
    final window = _currentServerTaskWindow;
    return window != null &&
        _timelineMarker(occurrence.incident, window) != null;
  }

  _TimelineMarker? _currentTimelineMarker(
    IncidentTriageRecord occurrence,
    _AcceptedServerTaskWindow window,
  ) {
    if (!_incidentTriage.isCurrentOccurrence(occurrence)) return null;
    final visible = incidents.where(
      (item) => item.key == occurrence.incident.key,
    );
    return visible.length == 1 ? _timelineMarker(visible.single, window) : null;
  }

  IncidentNodeTimelineScope? incidentNodeTimelineScope(
    IncidentTriageRecord occurrence,
  ) {
    final session = incidentDetailSession;
    final window = _currentServerTaskWindow;
    if (session == null || window == null) return null;
    final selected = _timelineMarker(occurrence.incident, window);
    if (selected == null ||
        _currentTimelineMarker(occurrence, window) != selected) {
      return null;
    }
    final report = IncidentNodeTimeline.fromHistory(
      anchor: selected.anchor,
      roster: window.inventory.nodes,
      history: window.history,
      historyObservedAt: window.readAt,
    );
    return report == null
        ? null
        : IncidentNodeTimelineScope._(
            session,
            occurrence,
            selected,
            window,
            report,
          );
  }

  bool isIncidentNodeTimelineCurrent(IncidentNodeTimelineScope scope) =>
      incidentDetailSession == scope._session &&
      identical(_currentServerTaskWindow, scope._window) &&
      _currentTimelineMarker(scope._occurrence, scope._window) == scope._marker;

  GuestPowerTimelineScope? guestPowerTimelineScope(Guest guest) {
    final session = taskInspectionSession;
    final window = _currentServerTaskWindow;
    if (session == null ||
        window == null ||
        window.history.values.length > 60 ||
        !GuestPowerTimeline.eligible(window.inventory, guest)) {
      return null;
    }
    return GuestPowerTimelineScope._(session, window, guest);
  }

  GuestPowerTimeline? readGuestPowerTimeline(GuestPowerTimelineScope scope) =>
      !isGuestPowerTimelineCurrent(scope)
      ? null
      : GuestPowerTimeline.fromHistory(
          inventory: scope._window.inventory,
          guest: scope.guest,
          history: scope._window.history,
          observedAt: scope._window.readAt,
        );

  bool isGuestPowerTimelineCurrent(GuestPowerTimelineScope scope) =>
      taskInspectionSession == scope._session &&
      identical(_currentServerTaskWindow, scope._window);

  IncidentGuestPowerScope? incidentGuestPowerScope(
    IncidentTriageRecord record,
  ) {
    final incident = record.incident, id = incident.ruleId;
    if (incident.source != CockpitIncidentSource.rule ||
        id == null ||
        incident.key != 'rule:$id' ||
        incident.guestVmid == null ||
        incident.storageId != null ||
        !_incidentTriage.isCurrentOccurrence(record, matchReviewState: true) ||
        !_thresholdAlertEngine.ownsActiveRuleIncident(incident)) {
      return null;
    }

    final window = _currentServerTaskWindow, session = incidentDetailSession;
    if (session == null ||
        window == null ||
        window.inventory.guests.length > 10000 ||
        thresholdAlertRules.length > maxForegroundThresholdRules) {
      return null;
    }
    final rules = thresholdAlertRules.where((r) => r.id == id).take(2).toList();
    if (rules.length != 1) return null;
    final rule = rules.single;
    if (!rule.enabled ||
        rule.metric != ForegroundThresholdMetric.guestCpu ||
        rule.storageId != null ||
        rule.node != incident.node ||
        rule.guestKind != incident.guestKind ||
        rule.guestVmid != incident.guestVmid) {
      return null;
    }
    final evidence = foregroundRuleEvidence(
      rule,
      profileId: session.connection.profileId,
      generation: session.connection.generation,
    );
    if (evidence == null ||
        (evidence.decision != RuleSampleDecision.triggered &&
            evidence.decision != RuleSampleDecision.active) ||
        evidence.trigger?.isAtSameMomentAs(incident.observedAt) != true ||
        incident.observedAt.microsecondsSinceEpoch <= 0 ||
        incident.observedAt.isAfter(evidence.at) ||
        !evidence.at.isAtSameMomentAs(window.inventory.fetchedAt) ||
        !GuestPowerTimeline.validSampleTime(evidence.at, window.readAt)) {
      return null;
    }
    final fraction = evidence.fraction;
    if (fraction == null ||
        !fraction.isFinite ||
        fraction < 0 ||
        fraction > 1) {
      return null;
    }

    final guests = window.inventory.guests
        .where((g) => g.vmid == rule.guestVmid)
        .take(2)
        .toList();
    if (guests.length != 1) return null;
    final guest = guests.single;
    if (guest.kind != rule.guestKind ||
        guest.node != rule.node ||
        guest.isTemplate ||
        !guest.isRunning ||
        guest.cpu != fraction) {
      return null;
    }
    final target = guestPowerTimelineScope(guest);
    return target == null
        ? null
        : IncidentGuestPowerScope._(record, target, evidence);
  }

  bool isIncidentGuestPowerCurrent(IncidentGuestPowerScope scope) {
    final target = scope.guestScope, session = target._session.connection;
    return incidentDetailSession == target._session &&
        isGuestPowerTimelineCurrent(target) &&
        _incidentTriage.isCurrentOccurrence(
          scope._occurrence,
          matchReviewState: true,
        ) &&
        _thresholdAlertEngine.ownsActiveRuleIncident(
          scope._occurrence.incident,
        ) &&
        identical(
          scope.evidence,
          foregroundRuleEvidence(
            scope.evidence.rule,
            profileId: session.profileId,
            generation: session.generation,
          ),
        );
  }

  GuestPowerTimeline? readIncidentGuestPower(IncidentGuestPowerScope scope) =>
      !isIncidentGuestPowerCurrent(scope)
      ? null
      : readGuestPowerTimeline(scope.guestScope)?.nearSample(scope.evidence.at);

  TaskWorkerRepeatScope? get taskWorkerRepeatScope {
    final session = taskInspectionSession;
    final window = _currentServerTaskWindow;
    if (session == null || window == null || window.history.values.isEmpty) {
      return null;
    }
    return TaskWorkerRepeatScope._(session, window);
  }

  bool isTaskWorkerRepeatCurrent(TaskWorkerRepeatScope scope) =>
      taskInspectionSession == scope._session &&
      identical(_currentServerTaskWindow, scope._window);

  ForegroundReadSession? get taskInspectionSession => _foregroundReadSession;

  /// Current connection for a user-selected incident detail link.
  ForegroundReadSession? get incidentDetailSession => _foregroundReadSession;

  Future<TaskInspection?> inspectTask({
    required String profileId,
    required int generation,
    required String node,
    required String upid,
    int logStart = 0,
  }) => _inspectTask(
    profileId: profileId,
    generation: generation,
    node: node,
    upid: upid,
    logStart: logStart,
  );

  /// The generic task viewer may still support a task ID after a refresh.
  /// A backup-originated link must instead stay with its exact source window.
  Future<TaskInspection?> inspectBackupFollowupTask(
    BackupTaskFollowupScope scope,
    ObservedBackupWorker worker, {
    required bool Function() reviewOpen,
    int logStart = 0,
    bool requiresBackupInvestigationReceipt = false,
  }) async {
    final task = currentBackupFollowupTask(scope, worker);
    if (task == null || !reviewOpen()) return null;
    return _inspectTask(
      profileId: scope.session.connection.profileId,
      generation: scope.session.connection.generation,
      node: task.node,
      upid: task.upid,
      logStart: logStart,
      requiresBackupInvestigationReceipt: requiresBackupInvestigationReceipt,
      backupReviewCurrent: () =>
          reviewOpen() && currentBackupFollowupTask(scope, worker) == task,
    );
  }

  Future<TaskInspection?> _inspectTask({
    required String profileId,
    required int generation,
    required String node,
    required String upid,
    required int logStart,
    bool Function()? backupReviewCurrent,
    bool requiresBackupInvestigationReceipt = false,
  }) async {
    final gateway = _gateway;
    final session = taskInspectionSession;
    bool current() =>
        taskInspectionSession == session &&
        (backupReviewCurrent?.call() ?? true);
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        gateway == null ||
        !current()) {
      return null;
    }
    final localTask = tasks
        .where((task) => task.node == node && task.upid == upid)
        .firstOrNull;
    if (localTask == null &&
        !serverTasks.any((task) => task.node == node && task.upid == upid)) {
      return null;
    }

    // Task reads are strictly on demand. Never retain task-log data in app
    // state or issue any mutation as part of viewing task details.
    ServerTaskStatus? status;
    TaskLogResult? log;
    String? statusError;
    String? logError;
    try {
      status = await gateway.taskStatus(
        TrackedTask(
          node: node,
          upid: upid,
          title: 'Task inspection',
          startedAt: DateTime.fromMillisecondsSinceEpoch(0),
          outcome: OperationOutcome.unknown,
          // Keep this the same status contract as the tracker for an exact
          // local power receipt; history-only tasks remain inspectable.
          requiresPowerReceipt:
              !requiresBackupInvestigationReceipt &&
              (localTask?.requiresPowerReceipt ?? false),
          requiresBackupInvestigationReceipt:
              requiresBackupInvestigationReceipt,
        ),
      );
    } on PveFailure catch (error) {
      statusError = error.message;
      if (error.status == 401 && current()) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
    } catch (_) {
      statusError = 'Could not read task status.';
    }
    if (!current()) return null;
    if (requiresBackupInvestigationReceipt &&
        (statusError != null ||
            status == null ||
            switch ((status.status, status.exitStatus)) {
              ('running', null) || ('stopped', 'OK' || 'failed') => false,
              _ => true,
            })) {
      // The workspace does not read or represent log evidence for an
      // unconfirmed worker. Legacy Task Details preserves independent reads.
      return null;
    }
    try {
      log = await gateway.taskLog(
        node,
        upid,
        start: logStart,
        retryRead: !requiresBackupInvestigationReceipt,
      );
    } on PveFailure catch (error) {
      logError = error.message;
      if (error.status == 401 && current()) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
    } catch (_) {
      logError = 'Could not read task log.';
    }
    if (!current()) return null;
    return TaskInspection(
      status: status,
      log: log,
      statusError: statusError,
      logError: logError,
    );
  }

  GuestSnapshotScope? guestSnapshotScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) => _guestConfigObservation(
    profileId: profileId,
    generation: generation,
    guest: guest,
    supported: _gateway != null,
    eligible: (target) => target.kind == 'qemu' || target.kind == 'lxc',
  );

  Future<GuestSnapshotInventory?> inspectGuestSnapshots({
    required String profileId,
    required int generation,
    required Guest guest,
  }) async {
    GuestSnapshotScope? scope() => guestSnapshotScope(
      profileId: profileId,
      generation: generation,
      guest: guest,
    );
    final observation = scope();
    final gateway = _gateway;
    if (gateway == null || observation == null) return null;

    bool current() => identical(gateway, _gateway) && scope() == observation;
    try {
      final result = await gateway.guestSnapshots(observation.guest);
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(generation, error.message);
        return null;
      }
      rethrow;
    }
  }

  static bool _isExactOnlineNode(Inventory inventory, String node) {
    if (!Node.isExactTargetName(node)) return false;
    final matches = inventory.nodes
        .where((item) => item.name.trim() == node)
        .take(2);
    return matches.length == 1 &&
        matches.single.name == node &&
        matches.single.status == 'online';
  }

  static bool _canVerifySnapshotPrivilege(
    GuestPermissionSnapshot permissions,
  ) =>
      permissions.exactPathReported &&
      !permissions.truncated &&
      permissions.malformedPrivileges == 0 &&
      permissions.has('VM.Snapshot');

  /// Reads only the exact guest's effective privileges and bounded snapshot
  /// list. This does not reserve the guest, check disk capability, or submit.
  Future<GuestSnapshotCreateReadiness?> inspectGuestSnapshotCreateReadiness(
    GuestSnapshotScope scope, {
    bool Function()? isOpen,
  }) async {
    final gateway = _gateway;
    final guest = scope.guest;
    final profileId = scope.session.profileId;
    final generation = scope.session.generation;
    bool current() =>
        identical(gateway, _gateway) &&
        !guest.isTemplate &&
        (guest.isRunning || guest.isStopped) &&
        !isGuestActionBlocked(guest) &&
        guestSnapshotScope(
              profileId: profileId,
              generation: generation,
              guest: guest,
            ) ==
            scope;
    bool reviewing() => current() && (isOpen?.call() ?? true);
    if (gateway is! GuestSnapshotCreateGateway || !reviewing()) return null;
    if (!_isExactOnlineNode(scope.observation, guest.node)) {
      return const GuestSnapshotCreateReadiness.blocked(
        'The guest node is not uniquely online. Refresh and check again.',
      );
    }
    final reader = gateway as GuestSnapshotCreateGateway;
    var readingSnapshots = false;
    try {
      final permissions = await reader.guestPermissions(guest);
      if (!reviewing()) return null;
      if (!_canVerifySnapshotPrivilege(permissions)) {
        return const GuestSnapshotCreateReadiness.blocked(
          'Could not verify VM.Snapshot on this guest.',
        );
      }
      readingSnapshots = true;
      final snapshots = await reader.guestSnapshots(guest);
      return reviewing()
          ? GuestSnapshotCreateReadiness.fromInventory(snapshots)
          : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(generation, error.message);
        return null;
      }
      if (!reviewing()) return null;
      return GuestSnapshotCreateReadiness.blocked(
        !readingSnapshots
            ? 'Could not verify VM.Snapshot on this guest.'
            : error.status == 403
            ? 'The snapshot list could not be checked. Verify VM.Audit on this guest.'
            : 'Could not check the snapshot list. Refresh and try again.',
      );
    }
  }

  static final _backupStorageId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  GuestBackupScanScope? guestBackupScanScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    final observation = inventory;
    final session = _foregroundReadSession;
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        !isInventoryFresh ||
        refreshing ||
        !_hasCurrentStorageRows ||
        observation == null) {
      return null;
    }
    final matches = observation.guests.where((item) => item.vmid == guest.vmid);
    if (matches.length != 1) return null;
    final target = matches.single;
    if (target.node != guest.node ||
        target.kind != guest.kind ||
        target.isTemplate ||
        (target.kind != 'qemu' && target.kind != 'lxc')) {
      return null;
    }

    final seen = <String>{};
    final ambiguous = <String>{};
    final eligible = <String>{};
    var limited = storageMessage != null || inventoryWarning != null;
    for (final storage in storages) {
      if (storage.node != target.node) continue;
      if (!seen.add(storage.id)) ambiguous.add(storage.id);
      if (!storage.contentTypes.contains('backup') ||
          storage.enabled == false ||
          storage.active == false) {
        continue;
      }
      if (!_backupStorageId.hasMatch(storage.id) ||
          storage.enabled == null ||
          storage.active == null) {
        limited = true;
        continue;
      }
      if (storage.enabled == true && storage.active == true) {
        eligible.add(storage.id);
      }
    }
    if (ambiguous.any(eligible.contains)) limited = true;
    eligible.removeAll(ambiguous);
    final ids = eligible.toList()..sort();
    if (ids.isEmpty) return null;
    return GuestBackupScanScope._(
      guest: target,
      eligibleStorageIds: List.unmodifiable(ids),
      discoveryLimited: limited,
      session: session,
      inventory: observation,
      storages: storages,
      storageMessage: storageMessage,
    );
  }

  bool isGuestBackupScanCurrent(GuestBackupScanScope scope) =>
      _foregroundReadSession == scope._session &&
      !refreshing &&
      isInventoryFresh &&
      _hasCurrentStorageRows &&
      identical(inventory, scope._inventory) &&
      identical(storages, scope._storages) &&
      storageMessage == scope._storageMessage;

  Future<GuestBackupOverview?> inspectGuestBackupOverview(
    GuestBackupScanScope scope, {
    bool Function()? isOpen,
  }) async {
    final gateway = _gateway;
    bool current() =>
        identical(gateway, _gateway) && isGuestBackupScanCurrent(scope);
    bool scanning() => (isOpen?.call() ?? true) && current();
    if (gateway == null || !scanning()) return null;
    final now = _inventoryClock();
    final ids = scope.eligibleStorageIds
        .take(GuestBackupOverview.maxStorages)
        .toList();
    Future<BackupStorageCheck> read(String storage) async {
      try {
        final result = await gateway.guestBackupArchives(scope.guest, storage);
        return BackupStorageCheck.fromInventory(
          storage: storage,
          guest: scope.guest,
          inventory: result,
          now: now,
        );
      } on PveFailure catch (error) {
        if (error.status == 401 && current()) {
          await _recordAuthenticatedReadLoss(
            scope._session.connection.generation,
            error.message,
          );
        }
        return BackupStorageCheck(
          storage: storage,
          status: error.status == 403
              ? BackupStorageCheckStatus.denied
              : BackupStorageCheckStatus.unavailable,
        );
      } catch (_) {
        return BackupStorageCheck(
          storage: storage,
          status: BackupStorageCheckStatus.unavailable,
        );
      }
    }

    final checks = <BackupStorageCheck>[];
    for (var i = 0; i < ids.length; i += 2) {
      if (!scanning()) return null;
      checks.addAll(await Future.wait(ids.skip(i).take(2).map(read)));
    }
    if (!scanning()) return null;
    return GuestBackupOverview(
      checks: checks,
      eligibleCount: scope.eligibleStorageIds.length,
      discoveryLimited: scope.discoveryLimited,
    );
  }

  ForegroundReadSession? guestBackupArchiveSession({
    required String profileId,
    required int generation,
    required Guest guest,
    required String storage,
  }) {
    final session = _foregroundReadSession;
    final target = _guestHistoryTarget(guest);
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        !isInventoryFresh ||
        !_hasCurrentStorageRows ||
        target == null ||
        target.isTemplate ||
        !_backupStorageId.hasMatch(storage)) {
      return null;
    }
    final matches = storages
        .where((item) => item.node == target.node && item.id == storage)
        .take(2);
    if (matches.length != 1) return null;
    final pool = matches.single;
    return pool.enabled == true &&
            pool.active == true &&
            pool.contentTypes.contains('backup')
        ? session
        : null;
  }

  Future<GuestBackupArchiveInventory?> inspectGuestBackupArchives({
    required String profileId,
    required int generation,
    required Guest guest,
    required String storage,
  }) async {
    ForegroundReadSession? scope() => guestBackupArchiveSession(
      profileId: profileId,
      generation: generation,
      guest: guest,
      storage: storage,
    );
    final session = scope();
    final gateway = _gateway;
    final target = _guestHistoryTarget(guest);
    if (session == null || gateway == null || target == null) return null;

    bool current() => identical(gateway, _gateway) && scope() == session;
    try {
      final result = await gateway.guestBackupArchives(target, storage);
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  Future<GuestRestorePlanPreflight?> inspectGuestRestorePlan({
    required String profileId,
    required int generation,
    required Guest guest,
    required GuestBackupArchive archive,
    required GuestRestorePlanRequest request,
    bool Function()? reviewIsCurrent,
  }) async {
    final gateway = _gateway;
    final session = _foregroundReadSession;
    final GuestBackupGateway? backupGateway = gateway is GuestBackupGateway
        ? gateway as GuestBackupGateway
        : null;
    final GuestCreateGateway? createGateway = gateway is GuestCreateGateway
        ? gateway as GuestCreateGateway
        : null;

    Guest? currentGuest() {
      final matches = inventory?.guests
          .where((item) => item.vmid == guest.vmid)
          .take(2);
      if (matches == null || matches.length != 1) return null;
      final match = matches.single;
      return match.node == guest.node && match.kind == guest.kind
          ? match
          : null;
    }

    if (session == null ||
        session.connection.generation != generation ||
        session.connection.profileId != profileId ||
        gateway == null ||
        backupGateway == null ||
        createGateway == null ||
        reviewIsCurrent?.call() == false) {
      return null;
    }

    final source = currentGuest();
    if (source == null) return null;
    if (archive.node != source.node ||
        archive.kind != source.kind ||
        archive.vmid != source.vmid) {
      throw const PveFailure(
        'Selected backup archive no longer matches this guest.',
      );
    }
    bool backupCapable(StoragePool item) =>
        item.enabled == true &&
        item.active == true &&
        item.contentTypes.contains('backup');
    final cachedSourceStorage = storages
        .where((item) => item.node == source.node && item.id == archive.storage)
        .take(2);
    if (cachedSourceStorage.length != 1 ||
        !backupCapable(cachedSourceStorage.single)) {
      return null;
    }

    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) throw PveFailure(validationError);
    if (normalized.targetNode != source.node) {
      throw const PveFailure(
        'Cross-node restore planning remains gated in this milestone.',
      );
    }

    final inventorySnapshot = inventory;
    final storageSnapshot = storages;
    bool stillCurrent() =>
        _foregroundReadSession == session &&
        identical(gateway, _gateway) &&
        identical(inventorySnapshot, inventory) &&
        identical(storageSnapshot, storages) &&
        currentGuest() != null &&
        reviewIsCurrent?.call() != false;

    Future<T?> authenticatedRead<T extends Object>(
      Future<T> Function() read,
    ) async {
      if (!stillCurrent()) return null;
      try {
        final result = await read();
        return stillCurrent() ? result : null;
      } on PveFailure catch (error) {
        if (!stillCurrent()) return null;
        if (error.status == 401) {
          await _recordAuthenticatedReadLoss(generation, error.message);
        }
        rethrow;
      }
    }

    final live = await authenticatedRead(gateway.inventory);
    if (live == null || !stillCurrent()) return null;
    if (live.malformedGuestRecords != 0) {
      throw const PveFailure(
        'Live inventory verification is incomplete. Restore planning was stopped.',
      );
    }

    final liveSources = live.guests
        .where((item) => item.vmid == source.vmid)
        .take(2);
    if (liveSources.length != 1 ||
        liveSources.single.node != source.node ||
        liveSources.single.kind != source.kind) {
      throw const PveFailure(
        'The source guest moved or disappeared during restore planning.',
      );
    }
    final liveSource = liveSources.single;

    final freshArchives = await authenticatedRead(
      () => gateway.guestBackupArchives(liveSource, archive.storage),
    );
    if (freshArchives == null || !stillCurrent()) return null;
    // Claim the exact volume ID before checking its other fields, so a
    // conflicting row cannot be filtered away and leave a false unique match.
    final volumeClaims = freshArchives.archives
        .where((item) => item.volid == archive.volid)
        .take(2);
    final candidate = volumeClaims.length == 1 ? volumeClaims.single : null;
    final exactArchive =
        freshArchives.storage == archive.storage &&
            candidate != null &&
            candidate.node == source.node &&
            candidate.storage == archive.storage &&
            candidate.kind == archive.kind &&
            candidate.vmid == archive.vmid
        ? candidate
        : null;
    // Size and other display metadata may be refreshed, but a creation time
    // already shown to the operator must still describe the same point.
    final sameCreationTime =
        archive.createdAt == null ||
        exactArchive?.createdAt?.millisecondsSinceEpoch ==
            archive.createdAt?.millisecondsSinceEpoch;
    final confirmedArchive = !freshArchives.incomplete && sameCreationTime
        ? exactArchive
        : null;
    final sourceArchiveVisible = confirmedArchive != null;

    final storageRead = await authenticatedRead(
      () => gateway.storageOverview([normalized.targetNode]),
    );
    if (storageRead == null || !stillCurrent()) return null;

    final targetNodes = live.nodes
        .where((item) => item.name.trim() == normalized.targetNode)
        .take(2);
    final targetNodeOnline =
        targetNodes.length == 1 &&
        targetNodes.single.name == normalized.targetNode &&
        targetNodes.single.status == 'online';
    var targetVmidAvailable = !live.guests.any(
      (item) => item.vmid == normalized.targetVmid,
    );
    String? vmidVerificationError;
    if (targetVmidAvailable) {
      // Cluster resources are ACL-filtered. Absence there cannot prove that a
      // VMID is free; nextid checks the server's cluster-wide namespace.
      try {
        final checked = await authenticatedRead(() async {
          await createGateway.assertVmidAvailable(normalized.targetVmid);
          return true;
        });
        if (checked == null) return null;
      } on PveFailure catch (error) {
        if (error.status == 401) rethrow;
        targetVmidAvailable = false;
        vmidVerificationError =
            'Target VMID availability could not be confirmed by the server. '
            'Overwrite restore remains gated.';
      }
      if (!stillCurrent()) return null;
    }
    // Count all claims before checking usability. A disabled duplicate does
    // not leave the enabled copy as trusted exact-path evidence.
    final sourceStorageMatches = storageRead.values
        .where((item) => item.node == source.node && item.id == archive.storage)
        .take(2);
    final sourceStorage = sourceStorageMatches.length == 1
        ? sourceStorageMatches.single
        : null;
    final sourceStorageUsable =
        storageRead.complete &&
        sourceStorage != null &&
        backupCapable(sourceStorage);

    final requiredTargetContent = source.kind == 'qemu' ? 'images' : 'rootdir';
    final targetStorageMatches = storageRead.values.where(
      (item) =>
          item.node == normalized.targetNode &&
          item.id == normalized.targetStorage,
    );
    final targetStorage = targetStorageMatches.length == 1
        ? targetStorageMatches.single
        : null;
    final targetStorageUsable =
        storageRead.complete &&
        targetStorage != null &&
        targetStorage.enabled == true &&
        targetStorage.active == true &&
        targetStorage.contentTypes.contains(requiredTargetContent);

    // Keep independently observed evidence, but a 401 still invalidates the
    // whole plan. Cache one result per exact ACL path for this preflight only.
    final permissionReads = <String, _RestorePermissionRead>{};
    Future<_RestorePermissionRead?> permissionEvidence(
      String path,
      Future<GuestPermissionSnapshot> Function() read,
    ) async {
      if (!stillCurrent()) return null;
      final cached = permissionReads[path];
      if (cached != null) return cached;
      final result = await authenticatedRead<_RestorePermissionRead>(() async {
        try {
          return (snapshot: await read(), status: null);
        } on PveFailure catch (error) {
          if (error.status == 401) rethrow;
          return (snapshot: null, status: error.status);
        }
      });
      if (result != null) permissionReads[path] = result;
      return result;
    }

    Future<_RestorePermissionRead?> vmidPermission(int vmid) =>
        permissionEvidence(
          '/vms/$vmid',
          () => createGateway.permissionsForVmid(vmid, retryRead: false),
        );
    Future<_RestorePermissionRead?> storagePermission(String storage) =>
        permissionEvidence(
          '/storage/$storage',
          () => backupGateway.permissionsForPath(
            '/storage/$storage',
            retryRead: false,
          ),
        );

    final vmPermissions = await vmidPermission(normalized.targetVmid);
    if (vmPermissions == null || !stillCurrent()) return null;
    final storagePermissions = await storagePermission(
      normalized.targetStorage,
    );
    if (storagePermissions == null || !stillCurrent()) return null;

    final version = active?.lastServerVersion;
    // These are hints from the reviewed ordinary PVE file-archive contract,
    // not a verified installed package tuple or proof of archive contents.
    final supportedSourceAclScope =
        version != null &&
        _reviewedRestoreSourceAclVersion.hasMatch(version) &&
        active?.allowInvalidCertificates == false &&
        Node.isExactTargetName(source.node) &&
        source.vmid >= 100 &&
        source.vmid <= 999999999 &&
        _restoreSourceStorageId.hasMatch(archive.storage) &&
        const {'dir', 'nfs', 'cifs'}.contains(sourceStorage?.type) &&
        confirmedArchive != null &&
        confirmedArchive.volid.startsWith(
          '${archive.storage}:backup/vzdump-${source.kind}-${source.vmid}-',
        );

    _RestorePermissionRead? sourceVmPermissions;
    _RestorePermissionRead? sourceStoragePermissions;
    if (sourceStorageUsable && supportedSourceAclScope) {
      sourceVmPermissions = await permissionEvidence(
        '/vms/${source.vmid}',
        () => backupGateway.permissionsForPath(
          '/vms/${source.vmid}',
          retryRead: false,
        ),
      );
      if (sourceVmPermissions == null || !stillCurrent()) return null;
      sourceStoragePermissions = await storagePermission(archive.storage);
      if (sourceStoragePermissions == null || !stillCurrent()) return null;
    }

    if (isProvisioningTargetBlocked(
      source.kind,
      normalized.targetNode,
      normalized.targetVmid,
    )) {
      targetVmidAvailable = false;
      vmidVerificationError =
          'Target VMID has a pending or uncertain operation in this session.';
    }
    String? permissionBlocker(
      _RestorePermissionRead read,
      String privilege,
      String target,
    ) {
      final snapshot = read.snapshot;
      if (snapshot == null) {
        final state = read.status == 403 ? 'denied' : 'unavailable';
        return 'Permission check $state for $target; $privilege could not be confirmed.';
      }
      if (!snapshot.exactPathReported) {
        return 'No exact permission report for $target; $privilege could not be confirmed.';
      }
      if (snapshot.has(privilege)) return null;
      if (snapshot.truncated || snapshot.malformedPrivileges != 0) {
        return 'Permission report incomplete for $target; $privilege could not be confirmed.';
      }
      return 'The active token does not report $privilege on $target.';
    }

    final vmPermissionBlocker = permissionBlocker(
      vmPermissions,
      'VM.Allocate',
      'target VMID ${normalized.targetVmid}',
    );
    final storagePermissionBlocker = permissionBlocker(
      storagePermissions,
      'Datastore.AllocateSpace',
      'target storage "${normalized.targetStorage}"',
    );

    RestoreSourceGrant sourceGrant(
      _RestorePermissionRead? read,
      String privilege,
    ) {
      if (read == null) return RestoreSourceGrant.notChecked;
      if (read.status == 403) return RestoreSourceGrant.denied;
      final snapshot = read.snapshot;
      if (snapshot == null || !snapshot.exactPathReported) {
        return RestoreSourceGrant.unavailable;
      }
      if (snapshot.has(privilege)) return RestoreSourceGrant.reported;
      return snapshot.truncated || snapshot.malformedPrivileges != 0
          ? RestoreSourceGrant.unavailable
          : RestoreSourceGrant.missing;
    }

    final blockers = <String>[];
    if (!sourceArchiveVisible) {
      blockers.add(
        freshArchives.truncated
            ? 'The selected archive could not be uniquely confirmed in the truncated fresh archive response.'
            : freshArchives.incomplete
            ? 'The selected archive could not be uniquely confirmed in the incomplete fresh archive response.'
            : exactArchive != null && !sameCreationTime
            ? 'The selected archive creation time could not be re-confirmed. Refresh archives and select the recovery point again.'
            : 'The selected archive could not be uniquely confirmed on the source backup storage.',
      );
    }
    if (!storageRead.complete) {
      blockers.add(
        'Storage inventory is incomplete; source and target storage state cannot be trusted.',
      );
    }
    if (!sourceStorageUsable) {
      blockers.add(
        'The source backup storage is no longer uniquely active and backup-capable.',
      );
    }
    if (!targetNodeOnline) {
      blockers.add('The target node is not currently online.');
    }
    if (!targetVmidAvailable) {
      blockers.add(
        vmidVerificationError ??
            'Target VMID ${normalized.targetVmid} is already in use. Overwrite restore remains gated.',
      );
    }
    if (!targetStorageUsable) {
      blockers.add(
        'Target storage "${normalized.targetStorage}" is not uniquely active with $requiredTargetContent content.',
      );
    }
    if (vmPermissionBlocker != null) blockers.add(vmPermissionBlocker);
    if (storagePermissionBlocker != null) {
      blockers.add(storagePermissionBlocker);
    }

    if (sourceVmPermissions != null && sourceStoragePermissions != null) {
      final sourceVmBlocker = permissionBlocker(
        sourceVmPermissions,
        'VM.Backup',
        'source archive guest',
      );
      final sourceStorageBlocker = permissionBlocker(
        sourceStoragePermissions,
        'Datastore.AllocateSpace',
        'source backup storage',
      );
      if (sourceVmBlocker != null) blockers.add(sourceVmBlocker);
      if (sourceStorageBlocker != null) blockers.add(sourceStorageBlocker);
    } else if (sourceArchiveVisible && sourceStorageUsable) {
      blockers.add(
        'Source permissions were not checked for this connection version, '
        'certificate policy or backup type.',
      );
    }

    final plan = GuestRestorePlanPreflight(
      sourceArchive: confirmedArchive ?? archive,
      targetNode: normalized.targetNode,
      targetVmid: normalized.targetVmid,
      targetStorage: normalized.targetStorage,
      status: blockers.isEmpty
          ? GuestRestorePlanStatus.preflightComplete
          : GuestRestorePlanStatus.blocked,
      sourceArchiveVisible: sourceArchiveVisible,
      sourceStorageUsable: sourceStorageUsable,
      targetNodeOnline: targetNodeOnline,
      targetVmidAvailable: targetVmidAvailable,
      targetStorageUsable: targetStorageUsable,
      vmAllocateAvailable: vmPermissionBlocker == null,
      datastoreAllocateSpaceAvailable: storagePermissionBlocker == null,
      storageReadComplete: storageRead.complete,
      sourceVmBackup: sourceGrant(sourceVmPermissions, 'VM.Backup'),
      sourceDatastoreAllocateSpace: sourceGrant(
        sourceStoragePermissions,
        'Datastore.AllocateSpace',
      ),
      targetStorageAvailableBytes: targetStorage?.available,
      blockers: List<String>.unmodifiable(blockers),
    );
    // Separate archive inspection needs a supported canonical volume and the
    // same version hints in both the selected and newly observed listings.
    // This binds the request scope, not the immutable bytes or integrity.
    if (plan.preflightComplete &&
        stillCurrent() &&
        gateway is RestoreArchiveConfigGateway &&
        inventorySnapshot != null &&
        confirmedArchive != null &&
        supportsRestoreArchiveConfig(confirmedArchive) &&
        archive.createdAt != null &&
        archive.sizeBytes != null &&
        archive.sizeBytes! > 0 &&
        confirmedArchive.sizeBytes == archive.sizeBytes) {
      _restoreArchiveConfigLeases[plan] = _RestoreArchiveConfigLease(
        gateway: gateway as RestoreArchiveConfigGateway,
        session: session,
        inventory: inventorySnapshot,
        storages: storageSnapshot,
      );
    }
    return plan;
  }

  bool canInspectRestoreArchiveConfig(GuestRestorePlanPreflight plan) =>
      restoreArchiveConfigRemaining(plan) != null;

  Duration? restoreArchiveConfigRemaining(GuestRestorePlanPreflight plan) {
    final lease = _restoreArchiveConfigLeases[plan];
    if (lease == null ||
        _foregroundReadSession != lease.session ||
        !identical(_gateway, lease.gateway) ||
        !identical(inventory, lease.inventory) ||
        !identical(storages, lease.storages) ||
        !isInventoryFresh ||
        refreshing ||
        isProvisioningTargetBlocked(
          plan.sourceArchive.kind,
          plan.targetNode,
          plan.targetVmid,
        )) {
      return null;
    }
    final remaining = _restoreArchiveConfigMaxAge - lease.age.elapsed;
    return remaining > Duration.zero ? remaining : null;
  }

  /// Advisory declarations for this exact read-only plan; consumes the one
  /// opt-in read before awaiting so no repeated/overlapping GET can start.
  Future<RestoreArchiveConfigEvidence?> inspectRestoreArchiveConfig(
    GuestRestorePlanPreflight plan, {
    required bool Function() isReviewCurrent,
    Future<void>? retired,
  }) async {
    final lease = _restoreArchiveConfigLeases[plan];
    final revoked = Completer<void>();
    bool current() =>
        !revoked.isCompleted &&
        isReviewCurrent() &&
        canInspectRestoreArchiveConfig(plan);
    if (lease == null || lease.used || !current()) return null;
    lease.used = true;

    void revoke() {
      if (!revoked.isCompleted) revoked.complete();
    }

    void stopWhenStale() {
      if (!current()) revoke();
    }

    final deadline = Timer(
      _restoreArchiveConfigMaxAge - lease.age.elapsed,
      revoke,
    );
    if (retired != null) unawaited(retired.then((_) => revoke()));
    addListener(stopWhenStale);
    try {
      final evidence = await lease.gateway.archiveConfiguration(
        plan.sourceArchive,
        isCurrent: current,
        revoked: revoked.future,
      );
      return current() ? evidence : null;
    } on PveFailure catch (error) {
      if (current() && error.status == 401) {
        await _recordAuthenticatedReadLoss(
          lease.session.connection.generation,
          error.message,
        );
      }
      return null;
    } finally {
      deadline.cancel();
      removeListener(stopWhenStale);
      revoke();
    }
  }

  GuestNetworkScope? guestNetworkScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    final session = _validatedReadSession;
    final snapshot = inventory;
    if (session == null ||
        session.profileId != profileId ||
        session.generation != generation ||
        !_foreground ||
        !isInventoryFresh ||
        refreshing ||
        snapshot == null ||
        inventoryWarning != null ||
        snapshot.malformedGuestRecords != 0 ||
        (guest.kind != 'qemu' && guest.kind != 'lxc') ||
        guest.isTemplate ||
        !supportsGuestNetworkVersion(active?.lastServerVersion) ||
        _gateway is! GuestNetworkGateway) {
      return null;
    }
    final matches = snapshot.guests
        .where((item) => item.vmid == guest.vmid)
        .take(2)
        .toList();
    if (matches.length != 1) return null;
    final exact = matches.single;
    if (!isGuestNetworkTarget(exact) ||
        exact.kind != guest.kind ||
        exact.node != guest.node ||
        exact.name != guest.name) {
      return null;
    }
    final nodes = snapshot.nodes
        .where((node) => node.name.trim() == exact.node)
        .take(2)
        .toList();
    if (nodes.length != 1 ||
        nodes.single.name != exact.node ||
        nodes.single.status != 'online') {
      return null;
    }
    return (
      session: session,
      observation: snapshot,
      guest: exact,
      foregroundEpoch: _foregroundEpoch,
    );
  }

  Future<({GuestNetworkInventory inventory, DateTime observedAt})?>
  inspectGuestNetwork(GuestNetworkScope scope) async {
    final gateway = _gateway;
    bool current() =>
        guestNetworkScope(
          profileId: scope.session.profileId,
          generation: scope.session.generation,
          guest: scope.guest,
        ) ==
        scope;
    if (gateway is! GuestNetworkGateway || !current()) return null;
    try {
      final result = await (gateway as GuestNetworkGateway)
          .guestNetworkAddresses(scope.guest);
      return current() ? (inventory: result, observedAt: DateTime.now()) : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.session.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  GuestConfigObservation? guestFilesystemScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) => _guestRuntimeObservation(
    profileId: profileId,
    generation: generation,
    guest: guest,
    supported: _gateway is GuestFilesystemGateway,
    eligible: isGuestFilesystemTarget,
  );

  GuestConfigObservation? guestOsScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) => _guestRuntimeObservation(
    profileId: profileId,
    generation: generation,
    guest: guest,
    supported: _gateway is GuestOsGateway,
    eligible: isGuestOsTarget,
  );

  GuestConfigObservation? _guestRuntimeObservation({
    required String profileId,
    required int generation,
    required Guest guest,
    required bool supported,
    required bool Function(Guest) eligible,
  }) {
    if (guest.kind != 'qemu' || guest.isTemplate) return null;
    final scope = _guestConfigObservation(
      profileId: profileId,
      generation: generation,
      guest: guest,
      supported:
          supported && supportsGuestNetworkVersion(active?.lastServerVersion),
      eligible: eligible,
    );
    if (scope == null) return null;
    final nodes = scope.observation.nodes
        .where((node) => node.name.trim() == scope.guest.node)
        .take(2)
        .toList();
    return nodes.length == 1 &&
            nodes.single.name == scope.guest.node &&
            nodes.single.status == 'online'
        ? scope
        : null;
  }

  Future<({GuestFilesystemInventory inventory, DateTime observedAt})?>
  inspectGuestFilesystems(GuestConfigObservation scope) async {
    final gateway = _gateway;
    if (gateway is! GuestFilesystemGateway) return null;
    final result = await _readGuestRuntime(
      scope,
      guestFilesystemScope,
      (gateway as GuestFilesystemGateway).guestFilesystems,
    );
    return result == null
        ? null
        : (inventory: result.report, observedAt: result.observedAt);
  }

  Future<({GuestOsReport report, DateTime observedAt})?> inspectGuestOs(
    GuestConfigObservation scope,
  ) async {
    final gateway = _gateway;
    if (gateway is! GuestOsGateway) return null;
    return _readGuestRuntime(
      scope,
      guestOsScope,
      (gateway as GuestOsGateway).guestOs,
    );
  }

  Future<({T report, DateTime observedAt})?> _readGuestRuntime<T>(
    GuestConfigObservation scope,
    GuestConfigObservation? Function({
      required String profileId,
      required int generation,
      required Guest guest,
    })
    capture,
    Future<T> Function(Guest) read,
  ) async {
    final gateway = _gateway;
    bool current() =>
        identical(gateway, _gateway) &&
        capture(
              profileId: scope.session.profileId,
              generation: scope.session.generation,
              guest: scope.guest,
            ) ==
            scope;
    if (!current()) return null;
    try {
      final report = await read(scope.guest);
      return current()
          ? (report: report, observedAt: _inventoryClock().toUtc())
          : null;
    } on PveFailure catch (failure) {
      if (!current()) return null;
      if (failure.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.session.generation,
          failure.message,
        );
        return null;
      }
      rethrow;
    }
  }

  GuestNotesScope? guestNotesScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) => _guestConfigObservation(
    profileId: profileId,
    generation: generation,
    guest: guest,
    supported:
        _gateway is GuestNotesGateway &&
        supportsGuestNotesVersion(active?.lastServerVersion),
    eligible: isGuestNotesTarget,
  );

  GuestFirewallScope? guestFirewallScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    final scope = _guestConfigObservation(
      profileId: profileId,
      generation: generation,
      guest: guest,
      supported:
          _gateway is GuestFirewallGateway &&
          supportsGuestFirewallVersion(active?.lastServerVersion),
      eligible: isGuestFirewallTarget,
    );
    if (scope == null) return null;
    final nodes = scope.observation.nodes
        .where((node) => node.name == guest.node)
        .take(2);
    return nodes.length == 1 && nodes.single.status == 'online' ? scope : null;
  }

  GuestFirewallScope? _guestFirewallRulesScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    if (_gateway is! GuestFirewallRulesGateway) return null;
    final scope = guestFirewallScope(
      profileId: profileId,
      generation: generation,
      guest: guest,
    );
    if (scope == null || !isGuestFirewallRulesTarget(scope.guest)) return null;
    final node = scope.guest.node;
    final matches = scope.observation.nodes
        .where((item) => item.name.trim() == node)
        .take(2);
    return matches.length == 1 &&
            matches.single.name == node &&
            matches.single.status == 'online'
        ? scope
        : null;
  }

  bool canInspectGuestFirewallRules(GuestFirewallScope scope) =>
      _guestFirewallRulesScope(
        profileId: scope.session.profileId,
        generation: scope.session.generation,
        guest: scope.guest,
      ) ==
      scope;

  Future<FirewallRules?> inspectGuestFirewallRules(
    GuestFirewallScope scope,
  ) async {
    final gateway = _gateway;
    if (gateway is! GuestFirewallRulesGateway) return null;
    final result = await _readGuestRuntime(
      scope,
      _guestFirewallRulesScope,
      (gateway as GuestFirewallRulesGateway).guestFirewallRules,
    );
    return result?.report;
  }

  GuestConfigObservation? _guestConfigObservation({
    required String profileId,
    required int generation,
    required Guest guest,
    required bool supported,
    required bool Function(Guest) eligible,
  }) {
    final session = _validatedReadSession;
    final snapshot = inventory;
    if (session == null ||
        session.profileId != profileId ||
        session.generation != generation ||
        !_foreground ||
        !isInventoryFresh ||
        refreshing ||
        snapshot == null ||
        inventoryWarning != null ||
        snapshot.malformedGuestRecords != 0 ||
        !supported) {
      return null;
    }
    final matches = snapshot.guests
        .where((item) => item.vmid == guest.vmid)
        .take(2);
    if (matches.length != 1) return null;
    final target = matches.single;
    if (!eligible(target) ||
        target.kind != guest.kind ||
        target.node != guest.node ||
        target.name != guest.name) {
      return null;
    }
    return (
      session: session,
      observation: snapshot,
      guest: target,
      foregroundEpoch: _foregroundEpoch,
    );
  }

  Future<GuestFirewall?> inspectGuestFirewall(GuestFirewallScope scope) async {
    final gateway = _gateway;
    bool current() =>
        guestFirewallScope(
          profileId: scope.session.profileId,
          generation: scope.session.generation,
          guest: scope.guest,
        ) ==
        scope;
    if (gateway is! GuestFirewallGateway || !current()) return null;
    try {
      final result = await (gateway as GuestFirewallGateway).guestFirewall(
        scope.guest,
      );
      return current() ? result : null;
    } on PveFailure catch (failure) {
      if (!current()) return null;
      if (failure.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.session.generation,
          failure.message,
        );
        return null;
      }
      rethrow;
    }
  }

  Future<GuestNotes?> inspectGuestNotes(GuestNotesScope scope) async {
    final gateway = _gateway;
    bool current() =>
        guestNotesScope(
          profileId: scope.session.profileId,
          generation: scope.session.generation,
          guest: scope.guest,
        ) ==
        scope;
    if (gateway is! GuestNotesGateway || !current()) return null;
    try {
      final notes = await (gateway as GuestNotesGateway).guestNotes(
        scope.guest,
      );
      return current() ? notes : null;
    } on PveFailure catch (failure) {
      if (!current()) return null;
      if (failure.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.session.generation,
          failure.message,
        );
        return null;
      }
      rethrow;
    }
  }

  GuestConfigObservation? guestConfigurationScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) => _guestConfigObservation(
    profileId: profileId,
    generation: generation,
    guest: guest,
    supported: _gateway != null,
    eligible: _guestConfigReadTarget,
  );

  Future<GuestConfiguration?> inspectGuestConfiguration(
    GuestConfigObservation scope,
  ) async {
    final gateway = _gateway;
    bool current() =>
        guestConfigurationScope(
          profileId: scope.session.profileId,
          generation: scope.session.generation,
          guest: scope.guest,
        ) ==
        scope;
    if (gateway == null || !current()) return null;
    try {
      final result = await gateway.guestConfiguration(scope.guest);
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.session.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  GuestConfigObservation? guestPermissionsScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) => _guestConfigObservation(
    profileId: profileId,
    generation: generation,
    guest: guest,
    supported: _gateway is GuestPermissionGateway,
    eligible: _guestConfigReadTarget,
  );

  static bool _guestConfigReadTarget(Guest guest) =>
      guest.vmid > 0 && (guest.kind == 'qemu' || guest.kind == 'lxc');

  Future<GuestPermissionSnapshot?> inspectGuestPermissions(
    GuestConfigObservation scope,
  ) async {
    final gateway = _gateway;
    bool current() =>
        guestPermissionsScope(
          profileId: scope.session.profileId,
          generation: scope.session.generation,
          guest: scope.guest,
        ) ==
        scope;
    if (gateway is! GuestPermissionGateway || !current()) return null;
    try {
      final report = await (gateway as GuestPermissionGateway).guestPermissions(
        scope.guest,
      );
      return current() ? report : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.session.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  Future<int?> suggestQemuCreateVmid({
    required String profileId,
    required int generation,
  }) async {
    final gateway = _gateway;
    final GuestCreateGateway? createGateway = gateway is GuestCreateGateway
        ? gateway as GuestCreateGateway
        : null;
    bool current() =>
        !_disposed && generation == _generation && active?.id == profileId;

    if (!current() ||
        createGateway == null ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        !isInventoryWriteSafe) {
      return null;
    }

    try {
      final result = await createGateway.nextFreeVmid();
      if (!current() ||
          !isInventoryWriteSafe ||
          inventory!.guests.any((guest) => guest.vmid == result)) {
        return null;
      }
      return result;
    } on PveFailure catch (error) {
      if (error.status == 401 && current()) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  Future<int?> suggestLxcCreateVmid({
    required String profileId,
    required int generation,
  }) async {
    final gateway = _gateway;
    final LxcCreateGateway? createGateway = gateway is LxcCreateGateway
        ? gateway as LxcCreateGateway
        : null;
    bool current() =>
        !_disposed && generation == _generation && active?.id == profileId;

    if (!current() ||
        createGateway == null ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        !isInventoryWriteSafe) {
      return null;
    }

    try {
      final result = await createGateway.nextFreeVmid();
      if (!current() ||
          !isInventoryWriteSafe ||
          inventory!.guests.any((guest) => guest.vmid == result)) {
        return null;
      }
      return result;
    } on PveFailure catch (error) {
      if (error.status == 401 && current()) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  Future<LxcCreateOptions?> inspectLxcCreateOptions({
    required String profileId,
    required int generation,
    required String node,
  }) async {
    final gateway = _gateway;
    final LxcCreateGateway? createGateway = gateway is LxcCreateGateway
        ? gateway as LxcCreateGateway
        : null;
    bool current() =>
        !_disposed && generation == _generation && active?.id == profileId;
    bool nodeOnline() {
      final matches = inventory?.nodes.where((item) => item.name == node);
      return matches != null &&
          matches.length == 1 &&
          matches.single.status == 'online';
    }

    if (!current() ||
        createGateway == null ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        !isInventoryWriteSafe ||
        !nodeOnline()) {
      return null;
    }

    try {
      final result = await createGateway.lxcCreateOptions(node);
      if (!current() || !isInventoryWriteSafe || !nodeOnline()) return null;
      return result;
    } on PveFailure catch (error) {
      if (error.status == 401 && current()) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  Future<int?> suggestTemplateCloneVmid({
    required String profileId,
    required int generation,
    required Guest source,
  }) async {
    final gateway = _gateway;
    final session = _foregroundReadSession;
    final snapshot = inventory;
    if (gateway is! GuestCloneGateway ||
        session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        snapshot == null ||
        !identical(_matchingCloneTemplate(snapshot, source), source) ||
        !_isExactOnlineNode(snapshot, source.node)) {
      return null;
    }

    bool current() =>
        session == _foregroundReadSession &&
        identical(gateway, _gateway) &&
        identical(snapshot, inventory) &&
        !refreshing &&
        isInventoryWriteSafe;
    if (!current()) return null;
    try {
      final result = await (gateway as GuestCloneGateway).nextFreeVmid();
      if (!current() || snapshot.guests.any((guest) => guest.vmid == result)) {
        return null;
      }
      return result;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  Guest? _guestHistoryTarget(Guest guest) {
    final matches = inventory?.guests
        .where((item) => item.vmid == guest.vmid)
        .take(2)
        .toList();
    if (matches == null || matches.length != 1) return null;
    final row = matches.single;
    return row.node == guest.node && row.kind == guest.kind ? row : null;
  }

  ForegroundReadSession? guestHistorySession({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    final session = _foregroundReadSession;
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        _guestHistoryTarget(guest) == null) {
      return null;
    }
    return session;
  }

  Future<GuestMetricSeries?> inspectGuestMetrics({
    required String profileId,
    required int generation,
    required Guest guest,
    required GuestMetricTimeframe timeframe,
  }) async {
    ForegroundReadSession? scope() => guestHistorySession(
      profileId: profileId,
      generation: generation,
      guest: guest,
    );
    final session = scope();
    final gateway = _gateway;
    final target = _guestHistoryTarget(guest);
    if (session == null || gateway == null || target == null) return null;

    bool current() => identical(gateway, _gateway) && scope() == session;
    try {
      final result = await gateway.guestMetrics(target, timeframe);
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  ForegroundReadSession? nodeHistorySession({
    required String profileId,
    required int generation,
    required String node,
  }) {
    final session = _foregroundReadSession;
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        inventory?.nodes.where((item) => item.name == node).take(2).length !=
            1) {
      return null;
    }
    return session;
  }

  Future<NodeMetricSeries?> inspectNodeMetrics({
    required String profileId,
    required int generation,
    required Node node,
    required NodeMetricTimeframe timeframe,
  }) async {
    ForegroundReadSession? scope() => nodeHistorySession(
      profileId: profileId,
      generation: generation,
      node: node.name,
    );
    final session = scope();
    final gateway = _gateway;
    if (session == null || gateway == null) return null;
    bool current() => identical(gateway, _gateway) && scope() == session;

    try {
      final result = await gateway.nodeMetrics(node.name, timeframe);
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  Inventory? powerReviewInventory({
    required String profileId,
    required int generation,
  }) {
    if (!_foreground ||
        _gateway == null ||
        refreshing ||
        active?.id != profileId ||
        _generation != generation ||
        !isInventoryWriteSafe ||
        inventoryWarning != null) {
      return null;
    }
    return inventory;
  }

  GuestPowerReviewFinding guestPowerReviewFinding(
    Inventory snapshot,
    Guest guest,
    GuestAction action, {
    required String profileId,
    required int generation,
  }) {
    if (!identical(
      snapshot,
      powerReviewInventory(profileId: profileId, generation: generation),
    )) {
      return GuestPowerReviewFinding.expired;
    }
    final matches = snapshot.guests
        .where((row) => row.vmid == guest.vmid)
        .take(2);
    if (matches.length != 1 ||
        !identical(matches.single, guest) ||
        guest.isTemplate ||
        (guest.kind != 'qemu' && guest.kind != 'lxc')) {
      return GuestPowerReviewFinding.ambiguousTarget;
    }
    final nodes = snapshot.nodes
        .where((node) => node.name.trim() == guest.node)
        .take(2);
    if (!Node.isExactTargetName(guest.node) ||
        nodes.length != 1 ||
        nodes.single.name != guest.node ||
        nodes.single.status != 'online') {
      return GuestPowerReviewFinding.unconfirmedNode;
    }
    if (isGuestActionBlocked(guest)) {
      return GuestPowerReviewFinding.unresolvedOperation;
    }
    if (!guest.isStopped && !guest.isRunning) {
      return GuestPowerReviewFinding.unknownState;
    }
    if (!action.allowedFor(guest)) {
      return GuestPowerReviewFinding.incompatibleState;
    }
    return GuestPowerReviewFinding.reportedMatch;
  }

  /// Read-only evidence for one selected row. A match never permits a write.
  Future<GuestPowerReviewFinding> inspectGuestPower(
    Inventory snapshot,
    Guest guest,
    GuestAction action, {
    required String profileId,
    required int generation,
    required bool Function() stillReviewing,
  }) async {
    GuestPowerReviewFinding local() => guestPowerReviewFinding(
      snapshot,
      guest,
      action,
      profileId: profileId,
      generation: generation,
    );
    final initial = local();
    if (initial != GuestPowerReviewFinding.reportedMatch) return initial;
    final gateway = _gateway;
    final scope = guestPermissionsScope(
      profileId: profileId,
      generation: generation,
      guest: guest,
    );
    if (gateway == null || scope == null) {
      return GuestPowerReviewFinding.readUnavailable;
    }
    bool sameObservation() =>
        guestPermissionsScope(
          profileId: profileId,
          generation: generation,
          guest: guest,
        ) ==
        scope;
    bool current() =>
        sameObservation() &&
        stillReviewing() &&
        local() == GuestPowerReviewFinding.reportedMatch;

    if (!current()) return GuestPowerReviewFinding.expired;
    try {
      final report = await inspectGuestPermissions(scope);
      if (!current() || report == null) return GuestPowerReviewFinding.expired;
      if (!report.exactPathReported ||
          report.malformedPrivileges != 0 ||
          report.truncated) {
        return GuestPowerReviewFinding.permissionIncomplete;
      }
      if (!report.has('VM.PowerMgmt')) {
        return GuestPowerReviewFinding.permissionMissing;
      }
      final status = await gateway.guestStatus(guest);
      if (!current()) return GuestPowerReviewFinding.expired;
      if (status != 'running' && status != 'stopped') {
        return GuestPowerReviewFinding.liveStateUnknown;
      }
      return status == guest.status
          ? GuestPowerReviewFinding.checkedMatch
          : GuestPowerReviewFinding.stateChanged;
    } on PveFailure catch (error) {
      if (error.status == 401 && sameObservation()) {
        await _recordAuthenticatedReadLoss(generation, error.message);
        return GuestPowerReviewFinding.expired;
      }
      if (!current()) return GuestPowerReviewFinding.expired;
      return error.status == 403
          ? GuestPowerReviewFinding.readDenied
          : GuestPowerReviewFinding.readUnavailable;
    } catch (_) {
      return current()
          ? GuestPowerReviewFinding.readUnavailable
          : GuestPowerReviewFinding.expired;
    }
  }

  NodeObservationScope? nodeWorkloadScope({
    required String profileId,
    required int generation,
    required String node,
  }) {
    final session = _foregroundReadSession;
    final observation = inventory;
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        refreshing ||
        !isInventoryFresh ||
        inventoryWarning != null ||
        observation == null ||
        observation.malformedGuestRecords != 0 ||
        node.isEmpty ||
        node.trim() != node) {
      return null;
    }
    final matches = observation.nodes
        .where((row) => row.name.trim() == node)
        .take(2);
    return matches.length == 1 && matches.single.name == node
        ? (
            session: session.connection,
            observation: observation,
            node: node,
            foregroundEpoch: session.foregroundEpoch,
          )
        : null;
  }

  StorageContentScope? storageContentScope(
    String node,
    String id, {
    bool installer = true,
  }) {
    final scope = _nodeObservationScope(
      node,
      supported:
          _gateway is StorageContentGateway &&
          StorageContent.validLocation(node, id),
    );
    if (scope == null ||
        storageMessage != null ||
        _storageObservation != _currentInventoryObservation ||
        !identical(storages, _observedStorageRows)) {
      return null;
    }
    final matches = storages
        .where((storage) => storage.node == node && storage.id == id)
        .take(2)
        .toList();
    if (matches.length != 1) return null;
    final storage = matches.single;
    if (storage.enabled != true ||
        storage.active != true ||
        !StorageContentKind.values.any(
          (kind) =>
              kind.installer == installer &&
              storage.contentTypes.contains(kind.content),
        )) {
      return null;
    }
    return (node: scope, storage: storage);
  }

  /// Local guest-ID matching uses only this original accepted node/storage
  /// observation. Reading volume content never renews the inventory deadline.
  ({DateTime at, Duration remaining})? storageVolumeEvidence(
    StorageContentScope scope,
  ) {
    final foreground = _foregroundEvidenceLifetime;
    final storageLifetime = _storageComparisonLifetime;
    if (foreground == null ||
        storageLifetime == null ||
        !identical(foreground.inventory, scope.node.observation) ||
        !identical(storageLifetime.inventory, scope.node.observation) ||
        _storageComparisonCoverage != null ||
        storages.length > 4096 ||
        storageContentScope(
              scope.storage.node,
              scope.storage.id,
              installer: false,
            ) !=
            scope) {
      return null;
    }
    // Same-named storage on a different node is legitimate. On the selected
    // node no lookalike/invalid ID or case alias may supply matching evidence.
    final node = scope.storage.node;
    final ids = <String>{};
    for (final pool in storages) {
      if (!StorageContent.validLocation(pool.node, scope.storage.id)) {
        return null;
      }
      if (pool.node.toLowerCase() != node.toLowerCase()) continue;
      if (pool.node != node ||
          !StorageContent.validLocation(pool.node, pool.id) ||
          !ids.add(pool.id.toLowerCase())) {
        return null;
      }
    }
    final at = _inventoryClock().toUtc();
    final a = foreground.remaining(at, _inventoryFreshFor);
    final b = storageLifetime.remaining(at, _inventoryFreshFor);
    return a == null || b == null ? null : (at: at, remaining: a < b ? a : b);
  }

  Future<StorageContent?> inspectStorageContent(
    StorageContentScope scope,
    StorageContentKind kind,
  ) async {
    bool current() =>
        storageContentScope(
          scope.storage.node,
          scope.storage.id,
          installer: kind.installer,
        ) ==
        scope;
    if (!current() || !scope.storage.contentTypes.contains(kind.content)) {
      return null;
    }
    try {
      final result = await (_gateway as StorageContentGateway).storageContent(
        scope.storage,
        kind,
      );
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(
          scope.node.session.generation,
          error.message,
        );
        return null;
      }
      rethrow;
    }
  }

  StoragePool? _storageHistoryTarget(StoragePool storage) {
    final matches = storages
        .where((item) => item.node == storage.node && item.id == storage.id)
        .take(2)
        .toList();
    return matches.length == 1 ? matches.single : null;
  }

  ForegroundReadSession? storageHistorySession({
    required String profileId,
    required int generation,
    required StoragePool storage,
  }) {
    final session = _foregroundReadSession;
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        !isInventoryFresh ||
        !_hasCurrentStorageRows ||
        _storageHistoryTarget(storage) == null) {
      return null;
    }
    return session;
  }

  Future<StorageMetricSeries?> inspectStorageMetrics({
    required String profileId,
    required int generation,
    required StoragePool storage,
    required StorageMetricTimeframe timeframe,
  }) async {
    ForegroundReadSession? scope() => storageHistorySession(
      profileId: profileId,
      generation: generation,
      storage: storage,
    );
    final session = scope();
    final gateway = _gateway;
    final target = _storageHistoryTarget(storage);
    final observation = _storageObservation;
    if (session == null || gateway == null || target == null) return null;

    bool current() =>
        identical(gateway, _gateway) &&
        _storageObservation == observation &&
        scope() == session;
    try {
      final result = await gateway.storageMetrics(target, timeframe);
      return current() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(generation, error.message);
      }
      rethrow;
    }
  }

  String _provisioningKey(String kind, String node, int vmid) =>
      '$kind:$node:$vmid';

  String _guestKey(Guest guest) =>
      _provisioningKey(guest.kind, guest.node, guest.vmid);

  // VMIDs share one cluster-wide namespace across nodes and guest types.
  String _provisioningVmidKey(int vmid) => 'provision:$vmid';

  bool isProvisioningTargetBlocked(String kind, String node, int vmid) {
    final key = _provisioningKey(kind, node, vmid);
    return _pendingGuestOperations.contains(key) ||
        _uncertainGuestOperations.contains(key) ||
        _pendingGuestOperations.contains(_provisioningVmidKey(vmid)) ||
        _uncertainGuestOperations.contains(_provisioningVmidKey(vmid));
  }

  bool isGuestFavorite(Guest guest) =>
      favoriteGuests.contains(_guestKey(guest));

  Future<void> saveThresholdAlertRule(
    ForegroundThresholdAlertRule rule, {
    required String expectedProfileId,
  }) async {
    final profile = active;
    if (profile == null || _disposed || profile.id != expectedProfileId) {
      return;
    }
    await repository.saveThresholdAlertRule(profile.id, rule);
    if (_disposed || active?.id != profile.id) return;
    thresholdAlertRules = repository.readThresholdAlertRules(profile.id);
    _thresholdAlertEngine.reconcileRules(thresholdAlertRules);
    _notify();
    await _syncScheduledThresholdRules(profile);
  }

  Future<void> deleteThresholdAlertRule(
    String ruleId, {
    required String expectedProfileId,
  }) async {
    final profile = active;
    if (profile == null || _disposed || profile.id != expectedProfileId) {
      return;
    }
    await repository.deleteThresholdAlertRule(profile.id, ruleId);
    if (_disposed || active?.id != profile.id) return;
    thresholdAlertRules = repository.readThresholdAlertRules(profile.id);
    _thresholdAlertEngine.reconcileRules(thresholdAlertRules);
    _notify();
    await _syncScheduledThresholdRules(profile);
  }

  Future<void> _syncScheduledThresholdRules(ConnectionProfile profile) async {
    final scheduler = _backgroundCheckScheduler;
    if (scheduler is AndroidBackgroundCheckScheduler && !Platform.isAndroid) {
      return;
    }
    if (scheduler is! ThresholdAwareBackgroundCheckScheduler) return;
    final thresholdScheduler =
        scheduler as ThresholdAwareBackgroundCheckScheduler;
    try {
      await thresholdScheduler.syncThresholdRules(
        profile.id,
        thresholdAlertRules,
      );
    } on BackgroundCheckException {
      try {
        await _backgroundCheckScheduler.disable(profile.id);
      } catch (_) {
        // The original synchronization failure remains authoritative.
      }
      rethrow;
    }
  }

  ({ForegroundReadSession session, _InventoryObservation observation})?
  _ruleEvidenceWindow;
  _InventoryWindowLifetime? _foregroundEvidenceLifetime;
  Timer? _foregroundEvidenceExpiryTimer;

  DateTime? _certificateLastAt;
  bool _certificateClockInvalid = false;
  DateTime? _nodeServicesLastAt;
  bool _nodeServicesClockInvalid = false;
  DateTime? _nodeVersionsLastAt;
  bool _nodeVersionsClockInvalid = false;
  DateTime? _maintenanceBackupLastAt;
  bool _maintenanceBackupClockInvalid = false;

  void _retireForegroundEvidenceWindow() {
    _certificateClockInvalid = false;
    _certificateLastAt = null;
    _nodeServicesLastAt = null;
    _nodeServicesClockInvalid = false;
    _nodeVersionsClockInvalid = false;
    _nodeVersionsLastAt = null;
    _maintenanceBackupLastAt = null;
    _maintenanceBackupClockInvalid = false;
    _ruleEvidenceWindow = null;
    _foregroundEvidenceLifetime = null;
    _foregroundEvidenceExpiryTimer?.cancel();
    _foregroundEvidenceExpiryTimer = null;
  }

  void _interruptThresholdSamples() {
    _retireForegroundEvidenceWindow();
    _thresholdAlertEngine.interruptSamples();
  }

  void _startForegroundEvidenceWindow(Inventory inventory) {
    final adoptedAt = _inventoryClock();
    final lifetime = _InventoryWindowLifetime(inventory, adoptedAt);
    final remaining = lifetime.remaining(adoptedAt, _inventoryFreshFor);
    if (remaining == null) return;
    _foregroundEvidenceLifetime = lifetime;
    // Start once on inventory adoption, not after waiting for supplements.
    // Unconditionally retire at the elapsed deadline even on a frozen clock.
    _foregroundEvidenceExpiryTimer = Timer(remaining, () {
      if (!identical(_foregroundEvidenceLifetime, lifetime)) return;
      final accepted =
          _ruleEvidenceWindow != null ||
          _maintenanceBackupLastAt != null ||
          _certificateLastAt != null ||
          _nodeServicesLastAt != null ||
          _nodeVersionsLastAt != null;
      _retireForegroundEvidenceWindow();
      if (accepted && !_disposed) notifyListeners();
    });
  }

  ForegroundRuleEvidence? foregroundRuleEvidence(
    ForegroundThresholdAlertRule rule, {
    required String profileId,
    required int generation,
  }) {
    final window = _ruleEvidenceWindow;
    final lifetime = _foregroundEvidenceLifetime;
    final live = _foregroundReadSession;
    if (window == null ||
        lifetime == null ||
        live == null ||
        live != window.session ||
        live.connection.profileId != profileId ||
        live.connection.generation != generation ||
        !_isCurrentInventoryObservation(window.observation) ||
        refreshing ||
        !identical(lifetime.inventory, inventory)) {
      return null;
    }
    if (!isInventoryFresh ||
        lifetime.remaining(_inventoryClock(), _inventoryFreshFor) == null) {
      _retireForegroundEvidenceWindow();
      // This getter can run during a widget build. Redraw other viewers
      // after the current stack without updating notification/widget policy.
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
      return null;
    }
    final matches = thresholdAlertRules
        .where((r) => r.id == rule.id)
        .take(2)
        .toList();
    if (matches.length != 1) return null;
    final report = _thresholdAlertEngine.ruleEvidence(matches.single);
    return report != null && report.matches(rule) ? report : null;
  }

  void _evaluateThresholdAlerts() {
    final snapshot = inventory;
    if (snapshot == null) return;
    _thresholdAlertEngine.evaluate(
      inventory: snapshot,
      storages: storages,
      rules: thresholdAlertRules,
      storageDataCurrent: storageMessage == null,
    );
    final session = _foregroundReadSession;
    final lifetime = _foregroundEvidenceLifetime;
    if (session == null ||
        lifetime == null ||
        !identical(lifetime.inventory, snapshot) ||
        lifetime.remaining(_inventoryClock(), _inventoryFreshFor) == null) {
      _retireForegroundEvidenceWindow();
      return;
    }
    _ruleEvidenceWindow = (
      session: session,
      observation: _currentInventoryObservation,
    );
  }

  Future<void> setNodeFavorite(
    Node node,
    bool favorite, {
    required String expectedProfileId,
    required int generation,
  }) async {
    final profile = active;
    final snapshot = inventory;
    if (profile == null ||
        snapshot == null ||
        !Node.canFavoriteName(node.name)) {
      return;
    }
    bool currentSession() =>
        !_disposed &&
        active?.id == expectedProfileId &&
        _generation == generation;
    bool currentRow() =>
        currentSession() && _foreground && identical(inventory, snapshot);
    if (!currentRow()) return;
    final matching = snapshot.nodes.where((item) => item.name == node.name);
    if (matching.length != 1 || !identical(matching.single, node)) return;

    await repository.setNodeFavorite(
      profile,
      node.name,
      favorite,
      canWrite: currentRow,
    );
    if (!currentSession()) return;
    _favoriteNodes = Set.unmodifiable(repository.readNodeFavorites(profile.id));
    _notify();
  }

  Future<void> setGuestFavorite(
    Guest guest,
    bool favorite, {
    String? expectedProfileId,
  }) async {
    final profile = active;
    if (profile == null ||
        _disposed ||
        (expectedProfileId != null && profile.id != expectedProfileId)) {
      return;
    }
    final key = _guestKey(guest);
    await repository.setGuestFavorite(profile.id, key, favorite);
    if (active?.id != profile.id || _disposed) return;
    if (_favoriteGuests.contains(key) != favorite) {
      final next = {..._favoriteGuests};
      if (favorite) {
        next.add(key);
      } else {
        next.remove(key);
      }
      _favoriteGuests = Set.unmodifiable(next);
    }
    _notify();
  }

  Future<void> toggleGuestFavorite(Guest guest, {String? expectedProfileId}) =>
      setGuestFavorite(
        guest,
        !isGuestFavorite(guest),
        expectedProfileId: expectedProfileId,
      );

  // Local review does not require a server, inventory read or credential.
  (ConnectionProfile, int, int, Object)? get guestPresetAccess {
    final profile = active;
    if (_disposed || !_foreground || connecting || profile == null) return null;
    if (!repository.guestPresetDestinationCurrent(profile)) return null;
    return (
      profile,
      _generation,
      _foregroundEpoch,
      repository.offlineCacheScope(profile.id),
    );
  }

  Future<bool> addGuestPreset(
    PortableGuestFilter filter,
    String name, {
    required (ConnectionProfile, int, int, Object) access,
    required Object revision,
    required bool Function() authorize,
  }) async {
    bool current() => guestPresetAccess == access && authorize();
    if (!current()) return false;
    final saved = await repository.appendPortableGuestFilter(
      profileId: access.$1.id,
      filter: filter,
      localName: name,
      reviewedRevision: revision,
      authorize: current,
    );
    // A previously authorized write belongs to the original profile. It may
    // finish after cover/disconnect; never apply that view or pop a new route.
    if (saved && guestPresetAccess == access) {
      guestSavedViews = repository.readGuestViews(access.$1.id);
      _notify();
    }
    return saved;
  }

  Future<SavedGuestView?> saveGuestView(
    SavedGuestView view, {
    required String expectedProfileId,
  }) async {
    final profile = active;
    if (profile == null || _disposed || profile.id != expectedProfileId) {
      return null;
    }
    await repository.saveGuestView(profile.id, view);
    if (_disposed || active?.id != profile.id) return null;
    guestSavedViews = repository.readGuestViews(profile.id);
    final normalizedName = view.name.toLowerCase();
    final saved = guestSavedViews.where(
      (item) => item.name.toLowerCase() == normalizedName,
    );
    _notify();
    return saved.isEmpty ? null : saved.first;
  }

  Future<void> deleteGuestView(
    String viewId, {
    required String expectedProfileId,
  }) async {
    final profile = active;
    if (profile == null || _disposed || profile.id != expectedProfileId) {
      return;
    }
    await repository.deleteGuestView(profile.id, viewId);
    if (_disposed || active?.id != profile.id) return;
    guestSavedViews = repository.readGuestViews(profile.id);
    _notify();
  }

  bool isGuestActionBlocked(Guest guest) {
    return isProvisioningTargetBlocked(guest.kind, guest.node, guest.vmid);
  }

  // Sharing is per live connection, not a saved preference. No identifier
  // leaves Dart; a reconnect (even to the same profile) needs fresh consent.
  ReadConnectionSession? _healthWidgetConsent;
  int? _publishedWidgetRevision;
  int? _widgetObservationEpoch;
  int _widgetCommand = 0;
  String? _healthWidgetError;
  String? get healthWidgetError => _healthWidgetError;
  bool get healthWidgetEnabled => _healthWidgetConsent != null;

  ForegroundReadSession? get healthWidgetSession =>
      !refreshing &&
          active?.allowInvalidCertificates == false &&
          _widgetObservationEpoch == _foregroundEpoch &&
          isInventoryFresh
      ? _foregroundReadSession
      : null;

  void setHealthWidgetEnabled(
    bool enabled, {
    required ForegroundReadSession? expectedSession,
  }) {
    if (_disposed) return;
    if (enabled) {
      if (expectedSession == null || expectedSession != healthWidgetSession) {
        return;
      }
      _healthWidgetConsent = expectedSession.connection;
      _healthWidgetError = null;
    } else {
      _clearHealthWidget();
    }
    _notify();
  }

  void _clearHealthWidget() {
    if (!healthWidgetEnabled && _healthWidgetError == null) return;
    _healthWidgetConsent = null;
    _publishedWidgetRevision = null;
    _healthWidgetError = null;
    unawaited(_replaceWidget(null));
  }

  Future<void> _replaceWidget(Inventory? observation) async {
    final command = ++_widgetCommand;
    final delivered = await AndroidHealthWidget.replace(observation);
    if (_disposed || command != _widgetCommand || delivered) return;
    if (observation != null) {
      _clearHealthWidget();
      _healthWidgetError =
          'Could not update the Android widget. Sharing is off.';
    } else {
      _healthWidgetError =
          'Android did not confirm removal. Remove the widget from your home screen.';
    }
    _notify();
  }

  void _syncHealthWidget() {
    if (!healthWidgetEnabled) return;
    if (_healthWidgetConsent != _validatedReadSession ||
        active?.allowInvalidCertificates != false ||
        message != null ||
        _widgetObservationEpoch == null) {
      _clearHealthWidget();
    } else if (_publishedWidgetRevision != _inventoryRevision &&
        healthWidgetSession != null) {
      _publishedWidgetRevision = _inventoryRevision;
      unawaited(_replaceWidget(inventory));
    }
  }

  void _notify() {
    if (_disposed) return;
    if (_recentScope != null && _recentScope != recentResourceScope) {
      _recentResources.clear();
      _recentScope = null;
    }
    _syncHealthWidget();
    notifyListeners();
  }

  Future<void> initialize() async {
    try {
      themePreference = repository.themePreference;
      autoRefreshPreference = repository.autoRefreshPreference;
      showNodeMetrics = repository.showNodeMetrics;
      highContrast = repository.highContrast;
      reduceMotion = repository.reduceMotion;
      notificationLockScreenPrivacy = repository.notificationLockScreenPrivacy;
      // Native state is required by WorkManager after the Dart isolate exits.
      // Do not block Flutter startup on a platform-channel response: Android
      // defaults to the stricter hidden mode until this best-effort sync lands.
      unawaited(
        _incidentNotifier.setLockScreenPrivacy(notificationLockScreenPrivacy),
      );
      profiles = repository.readProfiles();
      unawaited(repository.pruneOfflineCaches(_inventoryClock));
      unawaited(repository.removeLegacyTaskIncidentDetails());
      final selected = repository.activeId;
      if (selected != null) {
        final matches = profiles.where((profile) => profile.id == selected);
        if (matches.isNotEmpty) {
          await activate(matches.first);
        } else {
          // Do not silently connect to a different profile when the persisted
          // selection is missing or corrupt. Let the operator choose.
          await repository.setActive(null);
        }
      }
    } catch (_) {
      message = 'Could not load saved connections. Check local secure storage.';
    } finally {
      initialized = true;
      _notify();
    }
  }

  final _homeLayoutOwner = Object();
  bool _homeLayoutWriting = false;
  HomePreviewOrder get homeOrder => repository.homeOrder;
  HomeLayoutScope? get homeLayoutScope => _disposed || !_foreground
      ? null
      : (
          owner: _homeLayoutOwner,
          revision: repository.homeOrderRevision,
          foregroundEpoch: _foregroundEpoch,
        );

  Future<bool> saveHomeOrder(
    HomePreviewOrder order,
    HomeLayoutScope expected, {
    required bool Function() authorize,
  }) async {
    bool current() => homeLayoutScope == expected && authorize();
    if (_homeLayoutWriting || !current()) return false;
    _homeLayoutWriting = true;
    try {
      final saved = await repository.saveHomeOrder(order, authorize: current);
      if (saved && !_disposed) notifyListeners();
      return saved;
    } catch (_) {
      // An unacknowledged write must not replace the visible device layout.
      return false;
    } finally {
      _homeLayoutWriting = false;
    }
  }

  int _displayPreferenceWork = 0;
  int _displayPreferenceRevision = 0;
  bool _displayPreferencesKnown = true;
  final _usedPortableReviews = Expando<bool>();

  int get displayPreferenceRevision => _displayPreferenceRevision;
  bool get displayPreferencesKnown => _displayPreferencesKnown;
  bool get displayPreferencesBusy => _displayPreferenceWork != 0;

  PortableUiPreferences get displayPreferences => (
    theme: themePreference,
    highContrast: highContrast,
    reduceMotion: reduceMotion,
    showNodeMetrics: showNodeMetrics,
  );

  PortableSettingsObservation get _displayObservation =>
      (preferences: displayPreferences, revision: _displayPreferenceRevision);

  void _replaceObservedDisplayPreferences(PortableUiPreferences value) {
    themePreference = value.theme;
    highContrast = value.highContrast;
    reduceMotion = value.reduceMotion;
    showNodeMetrics = value.showNodeMetrics;
    _displayPreferencesKnown = true;
    _displayPreferenceRevision++;
  }

  /// The import review uses the current local observation. Only uncertainty
  /// calls for a new local read; it never activates or refreshes a connection.
  Future<PortableSettingsObservation?> readPortableUiPreferences() async {
    if (_disposed || displayPreferencesBusy) return null;
    if (_displayPreferencesKnown) return _displayObservation;
    _displayPreferenceWork++;
    try {
      final observed = await repository.reloadDisplayPreferences();
      if (_disposed) return null;
      _replaceObservedDisplayPreferences(observed);
      return _displayObservation;
    } catch (_) {
      return null;
    } finally {
      _displayPreferenceWork--;
      if (!_disposed) notifyListeners();
    }
  }

  Future<PortableSettingsApplyOutcome> applyPortableUiSetting(
    PortableSetting field,
    PortableSettingsPreview review,
    PortableSettingsApplyPermit permit,
  ) async {
    final previouslyUsed = _usedPortableReviews[review] == true;
    _usedPortableReviews[review] = true;
    if (displayPreferencesBusy) {
      permit.retire();
      return PortableSettingsApplyOutcome.busy;
    }
    bool reviewedDisplayIsCurrent() =>
        !_disposed &&
        _displayPreferencesKnown &&
        review.observationRevision == _displayPreferenceRevision &&
        review.isBasedOn(displayPreferences);
    if (previouslyUsed ||
        !reviewedDisplayIsCurrent() ||
        !review.changedFields.contains(field) ||
        !permit.allows(field)) {
      permit.retire();
      return PortableSettingsApplyOutcome.stale;
    }
    // Sample the one-shot route permit again at the write boundary. Busy
    // includes this request, so it must not be part of this second check.
    bool authorize() => permit.consume(field) && reviewedDisplayIsCurrent();
    final value = review.proposed;
    try {
      await _saveDisplayPreference(
        () => switch (field) {
          PortableSetting.theme => repository.setThemePreference(
            value.theme,
            authorize: authorize,
          ),
          PortableSetting.highContrast => repository.setHighContrast(
            value.highContrast,
            authorize: authorize,
          ),
          PortableSetting.reduceMotion => repository.setReduceMotion(
            value.reduceMotion,
            authorize: authorize,
          ),
          PortableSetting.showNodeMetrics => repository.setShowNodeMetrics(
            value.showNodeMetrics,
            authorize: authorize,
          ),
        },
        () {
          switch (field) {
            case PortableSetting.theme:
              themePreference = value.theme;
            case PortableSetting.highContrast:
              highContrast = value.highContrast;
            case PortableSetting.reduceMotion:
              reduceMotion = value.reduceMotion;
            case PortableSetting.showNodeMetrics:
              showNodeMetrics = value.showNodeMetrics;
          }
        },
        portability: true,
      );
    } on DisplayPreferencesWriteStale {
      return PortableSettingsApplyOutcome.stale;
    } catch (_) {
      return PortableSettingsApplyOutcome.unconfirmed;
    } finally {
      permit.retire();
    }
    return !_disposed &&
            _displayPreferencesKnown &&
            field.valueIn(displayPreferences) == field.valueIn(value)
        ? PortableSettingsApplyOutcome.saved
        : PortableSettingsApplyOutcome.unconfirmed;
  }

  Future<void> _saveDisplayPreference(
    Future<void> Function() write,
    VoidCallback accept, {
    bool portability = false,
  }) async {
    if (_disposed) return;
    var confirmed = false;
    _displayPreferenceWork++;
    try {
      await write();
      if (_disposed) return;
      accept();
      _displayPreferenceRevision++;
      confirmed = true;
    } on DisplayPreferencesWriteUnconfirmed catch (problem) {
      if (!_disposed) {
        if (problem.reloaded case final observed?) {
          _replaceObservedDisplayPreferences(observed);
        } else {
          _displayPreferencesKnown = false;
          _displayPreferenceRevision++;
        }
      }
      rethrow;
    } finally {
      _displayPreferenceWork--;
      if (!_disposed) {
        if (confirmed && !portability) {
          _notify(); // Preserve the normal settings-action notification path.
        } else {
          notifyListeners();
        }
      }
    }
  }

  Future<void> setThemePreference(AppThemePreference value) =>
      _saveDisplayPreference(
        () => repository.setThemePreference(value),
        () => themePreference = value,
      );

  Future<void> setAutoRefreshPreference(AutoRefreshPreference value) async {
    if (_disposed) return;
    await repository.setAutoRefreshPreference(value);
    if (_disposed) return;
    autoRefreshPreference = value;
    _scheduleAutoRefresh();
    _notify();
  }

  Future<void> setShowNodeMetrics(bool value) => _saveDisplayPreference(
    () => repository.setShowNodeMetrics(value),
    () => showNodeMetrics = value,
  );

  Future<void> setHighContrast(bool value) => _saveDisplayPreference(
    () => repository.setHighContrast(value),
    () => highContrast = value,
  );

  Future<void> setReduceMotion(bool value) => _saveDisplayPreference(
    () => repository.setReduceMotion(value),
    () => reduceMotion = value,
  );

  Future<bool> setNotificationLockScreenPrivacy(
    IncidentNotificationLockScreenPrivacy value,
  ) async {
    if (_disposed) return false;
    final previous = notificationLockScreenPrivacy;
    final applied = await _incidentNotifier.setLockScreenPrivacy(value);
    if (!applied) return false;
    if (_disposed) {
      await _incidentNotifier.setLockScreenPrivacy(previous);
      return false;
    }
    try {
      await repository.setNotificationLockScreenPrivacy(value);
    } catch (_) {
      // Keep the native worker/foreground setting aligned with the value the
      // UI still reports if local persistence fails.
      await _incidentNotifier.setLockScreenPrivacy(previous);
      rethrow;
    }
    if (_disposed) return false;
    notificationLockScreenPrivacy = value;
    _notify();
    return true;
  }

  Future<bool> setForegroundNotificationPolicy(
    ForegroundNotificationPolicy policy, {
    required String expectedProfileId,
  }) async {
    final profile = active;
    if (_disposed || profile == null || profile.id != expectedProfileId) {
      return false;
    }
    final generation = _generation;
    final validated = ForegroundNotificationPolicy.fromJson(policy.toJson());
    if (validated.enabled && !foregroundNotificationPolicy.enabled) {
      final granted = await _incidentNotifier.requestPermission();
      if (!granted ||
          _disposed ||
          active?.id != expectedProfileId ||
          generation != _generation) {
        return false;
      }
    }
    await repository.saveForegroundNotificationPolicy(
      expectedProfileId,
      validated,
    );
    if (_disposed ||
        active?.id != expectedProfileId ||
        generation != _generation) {
      return false;
    }
    foregroundNotificationPolicy = validated;
    _notify();
    return true;
  }

  Future<bool> _applyIncidentMaintenanceNative(
    String profileId,
    DateTime? until,
  ) {
    final notifier = _incidentNotifier;
    if (notifier is! IncidentMaintenanceNotifier) {
      return Future<bool>.value(true);
    }
    final maintenanceNotifier = notifier as IncidentMaintenanceNotifier;
    return maintenanceNotifier.setMaintenanceUntil(
      profileId: profileId,
      until: until,
    );
  }

  Future<bool> setIncidentNotificationMaintenanceUntil(
    DateTime? until, {
    required String expectedProfileId,
  }) async {
    final profile = active;
    if (_disposed || profile == null || profile.id != expectedProfileId) {
      return false;
    }
    final generation = _generation;
    final now = DateTime.now().toUtc();
    final validated = validateIncidentMaintenanceUntil(until, now: now);
    final previous =
        isIncidentMaintenanceActive(incidentNotificationMaintenanceUntil, now)
        ? incidentNotificationMaintenanceUntil?.toUtc()
        : null;

    final applied = await _applyIncidentMaintenanceNative(
      expectedProfileId,
      validated,
    );
    if (!applied) return false;
    if (_disposed ||
        active?.id != expectedProfileId ||
        generation != _generation) {
      await _applyIncidentMaintenanceNative(expectedProfileId, previous);
      return false;
    }

    try {
      await repository.saveIncidentNotificationMaintenanceUntil(
        expectedProfileId,
        validated,
      );
    } catch (_) {
      await _applyIncidentMaintenanceNative(expectedProfileId, previous);
      rethrow;
    }
    if (_disposed ||
        active?.id != expectedProfileId ||
        generation != _generation) {
      return false;
    }
    incidentNotificationMaintenanceUntil = validated;
    _notify();
    return true;
  }

  // Local settings review, including when no connection has been activated.
  (int, int)? get siteGroupEditSession =>
      !_disposed && _foreground && !connecting
      ? (_generation, _foregroundEpoch)
      : null;

  Future<SiteGroupChange> changeConnectionSite(
    ConnectionProfile target,
    String? label, {
    required (int, int) session,
    required Object configuration,
    required Object revision,
    required bool Function() routeCurrent,
  }) async {
    bool current() {
      if (siteGroupEditSession != session ||
          !routeCurrent() ||
          _deletingProfiles.contains(target.id)) {
        return false;
      }
      final matches = profiles.where((p) => p.id == target.id);
      return matches.length == 1 &&
          matches.single.name == target.name &&
          matches.single.endpoint == target.endpoint &&
          matches.single.allowInvalidCertificates ==
              target.allowInvalidCertificates;
    }

    if (!current()) return SiteGroupChange.stale;
    final result = await repository.changeSiteGroup(
      target,
      label,
      expectedConfiguration: configuration,
      expectedRevision: revision,
      authorize: current,
    );
    _notify();
    return result;
  }

  OfflineCacheClearReview? reviewOfflineCacheClear(ConnectionProfile target) {
    if (_disposed ||
        !_foreground ||
        connecting ||
        _deletingProfiles.contains(target.id)) {
      return null;
    }
    bool sameConfig(ConnectionProfile p) =>
        p.name == target.name &&
        p.endpoint == target.endpoint &&
        p.allowInvalidCertificates == target.allowInvalidCertificates;
    for (final source in [profiles, repository.readProfiles()]) {
      final matches = source.where((p) => p.id == target.id);
      if (matches.length != 1 || !sameConfig(matches.single)) return null;
    }
    return (
      profileId: target.id,
      name: target.name,
      endpoint: target.endpoint,
      allowInvalidCertificates: target.allowInvalidCertificates,
      configuration: repository.offlineCacheScope(target.id),
      cacheRevision: repository.offlineCacheRevision(target.id),
      generation: _generation,
      foregroundEpoch: _foregroundEpoch,
    );
  }

  Future<OfflineCacheClearResult> clearReviewedOfflineCaches(
    OfflineCacheClearReview review, {
    required bool Function() routeCurrent,
  }) async {
    final target = ConnectionProfile(
      id: review.profileId,
      name: review.name,
      endpoint: review.endpoint,
      allowInvalidCertificates: review.allowInvalidCertificates,
    );
    bool current() =>
        routeCurrent() && reviewOfflineCacheClear(target) == review;
    if (!current()) return OfflineCacheClearResult.expired;
    return repository.clearReviewedOfflineSnapshots(
      review.profileId,
      configuration: review.configuration,
      revision: review.cacheRevision,
      authorize: current,
      onDispatch: () {
        if (!_disposed && active?.id == review.profileId) {
          cachedOverview = null;
          cachedInventory = null;
          _notify();
        }
      },
    );
  }

  bool canReviewInactiveSavedCounts(ConnectionProfile profile) =>
      !_disposed &&
      _foreground &&
      !connecting &&
      active?.id != profile.id &&
      !_deletingProfiles.contains(profile.id) &&
      !_credentialRecoveryBlocksResume(profile.id) &&
      !profile.allowInvalidCertificates &&
      repository.offlineOverviewEnabled(profile.id);

  InactiveSavedCountsReview? beginInactiveSavedCountsReview(
    ConnectionProfile profile,
  ) {
    if (!canReviewInactiveSavedCounts(profile)) return null;
    final review = repository.reviewSavedOfflineCounts(
      profile,
      now: _inventoryClock(),
    );
    if (review == null) return null;
    return InactiveSavedCountsReview._(
      profile.id,
      _generation,
      _foregroundEpoch,
      review,
    );
  }

  DateTime get savedCountsPreviewTime => _inventoryClock();

  bool inactiveSavedCountsReviewCurrent(InactiveSavedCountsReview review) =>
      !_disposed &&
      _foreground &&
      !connecting &&
      _generation == review._generation &&
      _foregroundEpoch == review._foregroundEpoch &&
      active?.id != review._profileId &&
      !_deletingProfiles.contains(review._profileId) &&
      !_credentialRecoveryBlocksResume(review._profileId) &&
      repository.savedOfflineCountsReviewCurrent(
        review._review,
        _inventoryClock(),
      );

  Future<OfflineOverview?> readInactiveSavedCounts(
    InactiveSavedCountsReview review, {
    required bool Function() routeCurrent,
  }) => repository.readReviewedOfflineCounts(
    review._review,
    authorize: () => routeCurrent() && inactiveSavedCountsReviewCurrent(review),
    now: _inventoryClock,
  );

  (int, int, int, int, String?)? get _siteCountsSession =>
      _disposed || !_foreground || connecting
      ? null
      : (
          _generation,
          _foregroundEpoch,
          _networkEpoch,
          _offlineAuthEpoch,
          active?.id,
        );

  SiteOverviewReview? beginSiteOverview(String site) {
    final session = _siteCountsSession, roster = repository.connectionSites;
    final revision = repository.stableSiteOverviewRevision;
    final members = roster.overviewMembers(site, profiles);
    if (session == null ||
        revision == null ||
        members == null ||
        members.any((p) => _deletingProfiles.contains(p.id))) {
      return null;
    }
    return SiteOverviewReview._(
      this,
      site,
      members,
      session,
      revision,
      roster,
      {for (final p in members) p.id: repository.offlineCacheScope(p.id)},
    );
  }

  bool siteOverviewCurrent(SiteOverviewReview review) {
    if (!identical(review._owner, this) || review._retired) return false;
    final roster = repository.connectionSites;
    if (_siteCountsSession == review._session &&
        identical(review._revision, repository.stableSiteOverviewRevision) &&
        identical(roster, review._roster) &&
        roster.includesExactRoster(profiles) &&
        profiles.where((p) => roster.groupOf(p) == review.site).length ==
            review.members.length &&
        review.members.every(
          (p) =>
              !_deletingProfiles.contains(p.id) &&
              identical(
                review._configs[p.id],
                repository.offlineCacheScope(p.id),
              ),
        )) {
      return true;
    }
    review._retired = true;
    return false;
  }

  (String, String, String, bool)? get _renameActiveIdentity {
    final p = active;
    return p == null
        ? null
        : (p.id, p.name, p.endpoint, p.allowInvalidCertificates);
  }

  SiteGroupRenameReview? beginSiteGroupRename(String site) {
    final revision = repository.siteRenameRevision;
    if (revision == null) return null;
    final scope = beginSiteOverview(site);
    if (scope == null ||
        (active != null && scope._roster.indexOf(active!) == null) ||
        scope._roster.renameMembers(site, profiles) == null) {
      return null;
    }
    return SiteGroupRenameReview._(
      scope,
      revision,
      repository.activeId,
      _renameActiveIdentity,
    );
  }

  // Remains meaningful after our own write has advanced the roster revision:
  // never show a completion from another active settings session.
  bool siteGroupRenameAccess(SiteGroupRenameReview review) =>
      identical(review._scope._owner, this) &&
      _siteCountsSession == review._scope._session &&
      review._activeIdentity == _renameActiveIdentity &&
      review._activePreference == repository.activeId;

  bool siteGroupRenameCurrent(SiteGroupRenameReview review) =>
      identical(review._revision, repository.siteRenameRevision) &&
      siteGroupRenameAccess(review) &&
      siteOverviewCurrent(review._scope);

  Future<SiteGroupChange> renameConnectionSite(
    SiteGroupRenameReview review,
    String destination, {
    required bool Function() routeCurrent,
  }) async {
    bool current() => routeCurrent() && siteGroupRenameCurrent(review);
    if (!current()) return SiteGroupChange.stale;
    return repository.renameSiteGroup(
      source: review.source,
      destination: destination,
      profiles: profiles,
      reviewedRoster: review._scope._roster,
      revision: review._revision,
      authorize: current,
    );
  }

  bool? siteCountConsent(ConnectionProfile p) =>
      _credentialRecoveryBlocksResume(p.id) || p.allowInvalidCertificates
      ? null
      : repository.confirmedOverviewConsent(p.id);

  SavedOfflineCountsReview? beginSiteMemberCounts(
    SiteOverviewReview site,
    ConnectionProfile p,
  ) {
    if (!siteOverviewCurrent(site) ||
        !site.members.contains(p) ||
        siteCountConsent(p) != true) {
      return null;
    }
    final now = _inventoryClock();
    final h = repository.reviewSavedOfflineCounts(p, now: now);
    return h != null && repository.siteCountReviewCurrent(h, now) ? h : null;
  }

  // Merely building a menu must not inspect anyone's saved observation.
  bool canOfferSavedCountsPair(ConnectionProfile selected) {
    final origin = active;
    return origin != null &&
        canReviewInactiveSavedCounts(selected) &&
        !origin.allowInvalidCertificates &&
        !_deletingProfiles.contains(origin.id) &&
        !_credentialRecoveryBlocksResume(origin.id) &&
        repository.offlineOverviewEnabled(origin.id);
  }

  bool _savedPairTargetsCurrent(
    ConnectionProfile origin,
    ConnectionProfile selected,
  ) {
    bool same(ConnectionProfile? a, ConnectionProfile b) =>
        a != null &&
        a.id == b.id &&
        a.name == b.name &&
        a.endpoint == b.endpoint &&
        a.allowInvalidCertificates == b.allowInvalidCertificates;
    if (!same(active, origin) ||
        !canOfferSavedCountsPair(selected) ||
        profiles.length > maxSavedCountPairProfiles) {
      return false;
    }
    final originMatches = profiles.where((p) => p.id == origin.id);
    final selectedMatches = profiles.where((p) => p.id == selected.id);
    if (originMatches.length != 1 ||
        selectedMatches.length != 1 ||
        !same(originMatches.single, origin) ||
        !same(selectedMatches.single, selected)) {
      return false;
    }
    return countPairLabelsUnambiguous(
          origin,
          selected,
          profiles.map((p) => (id: p.id, name: p.name)),
        ) &&
        repository.savedCountPairRosterCurrent(origin, selected);
  }

  SavedCountsPairReview? beginSavedCountsPair(ConnectionProfile selected) {
    final origin = active;
    if (origin == null || !_savedPairTargetsCurrent(origin, selected)) {
      return null;
    }
    final now = _inventoryClock();
    final a = repository.reviewSavedOfflineCounts(origin, now: now);
    final b = repository.reviewSavedOfflineCounts(selected, now: now);
    if (a == null || b == null) return null;
    return SavedCountsPairReview._(
      this,
      origin,
      selected,
      _generation,
      _foregroundEpoch,
      a,
      b,
    );
  }

  bool savedCountsPairCurrent(SavedCountsPairReview pair) {
    if (!identical(pair._owner, this) || pair._retired) return false;
    final now = _inventoryClock();
    if (_generation != pair._generation ||
        _foregroundEpoch != pair._foregroundEpoch ||
        !_savedPairTargetsCurrent(pair.active, pair.selected) ||
        !repository.savedOfflineCountsReviewCurrent(pair._activeCounts, now) ||
        !repository.savedOfflineCountsReviewCurrent(
          pair._selectedCounts,
          now,
        )) {
      pair._retired = true;
      return false;
    }
    return true;
  }

  Future<({OfflineOverview active, OfflineOverview selected})?>
  readSavedCountsPair(
    SavedCountsPairReview pair, {
    required bool Function() routeCurrent,
  }) async {
    bool current() => routeCurrent() && savedCountsPairCurrent(pair);
    if (!current()) return null;
    final result = await repository.readReviewedCountPair(
      pair._activeCounts,
      pair._selectedCounts,
      authorize: current,
      now: _inventoryClock,
    );
    return result != null && current() ? result : null;
  }

  bool Function() _offlineCacheWriteGuard(
    String profileId,
    Inventory observation,
  ) {
    final generation = _generation;
    final networkEpoch = _networkEpoch;
    final authEpoch = _offlineAuthEpoch;
    final scope = _offlineCacheScope ?? repository.offlineCacheScope(profileId);
    final revision = _inventoryCacheRevision;
    // Evaluated in the repository's serialized write queue, not just when a
    // caller enqueues work behind a profile edit or another preference write.
    return () =>
        !_disposed &&
        generation == _generation &&
        networkEpoch == _networkEpoch &&
        authEpoch == _offlineAuthEpoch &&
        active?.id == profileId &&
        deviceNetworkState != DeviceNetworkState.unavailable &&
        message == null &&
        identical(inventory, observation) &&
        identical(revision, repository.offlineCacheRevision(profileId)) &&
        identical(scope, repository.offlineCacheScope(profileId));
  }

  Future<void> setOfflineOverviewEnabled(bool enabled) async {
    final profileId = active?.id;
    if (_disposed || profileId == null) return;
    await repository.setOfflineOverviewEnabled(profileId, enabled);
    if (_disposed || active?.id != profileId) return;
    offlineOverviewEnabled = enabled;
    if (!enabled) {
      cachedOverview = null;
    } else if (isInventoryWriteSafe) {
      try {
        final observation = inventory!;
        await repository.saveOfflineOverview(
          profileId,
          OfflineOverview.fromInventory(observation),
          canWrite: _offlineCacheWriteGuard(profileId, observation),
        );
      } catch (_) {
        // Cache persistence is optional; never change live authorization.
      }
    }
    _notify();
  }

  Future<void> setOfflineInventoryEnabled(bool enabled) async {
    final profileId = active?.id;
    if (_disposed || profileId == null) return;
    await repository.setOfflineInventoryEnabled(profileId, enabled);
    if (_disposed || active?.id != profileId) return;
    offlineInventoryEnabled = enabled;
    if (!enabled) {
      cachedInventory = null;
    } else if (isInventoryWriteSafe) {
      final observation = inventory!;
      final guard = _offlineCacheWriteGuard(profileId, observation);
      final snapshot = OfflineInventorySnapshot.fromInventory(observation);
      try {
        if (snapshot == null) {
          await repository.clearOfflineInventory(profileId, canWrite: guard);
        } else {
          await repository.saveOfflineInventory(
            profileId,
            snapshot,
            canWrite: guard,
          );
        }
      } catch (_) {
        // The detailed offline list is display-only optional metadata.
      }
    }
    _notify();
  }

  Future<void> _clearOfflineAfterAuth(int generation) async {
    if (_disposed || generation != _generation) return;
    final profileId = active?.id;
    _offlineAuthEpoch++;
    _retireBackupTaskWindow();
    _interruptThresholdSamples();
    _authRejectedGeneration = generation;
    if (_gatewayValidated || serverTasks.isNotEmpty) {
      serverTaskMessage = _staleTaskHistory;
    }
    cachedOverview = null;
    cachedInventory = null;
    if (profileId == null) {
      _notify();
      return;
    }
    final scope = _offlineCacheScope ?? repository.offlineCacheScope(profileId);
    // Queue the erasure before notifying so any new observation still follows
    // it, but hide the rejected session without waiting for preference I/O.
    final cleanup = Future<void>.sync(
      () => repository.clearOfflineCaches(profileId, scope: scope),
    );
    _notify();
    try {
      await cleanup;
    } catch (_) {
      // In-memory snapshots are already invalidated even if local I/O fails.
    }
  }

  Future<void> _recordAuthenticatedReadLoss(
    int generation,
    String errorMessage,
  ) async {
    if (_disposed || generation != _generation) return;
    message = errorMessage;
    await _clearOfflineAfterAuth(generation);
  }

  RejectedConnectionScope? _savingRejectedCredential;
  final _scheduledCredentialDispatch = <String, Object>{};
  final _credentialRecoveryNeedsReopen = <String>{};
  ({String profileId, int generation, Object configuration})?
  _awaitingExplicitCredentialRefresh;

  bool _credentialRecoveryBlocksResume(String profileId) =>
      _savingRejectedCredential?.profileId == profileId ||
      _credentialRecoveryNeedsReopen.contains(profileId) ||
      repository.hasUnconfirmedCredentialReplacement(profileId);

  bool get _hasUnsettledCredentialRecoveryOperation =>
      _pendingGuestOperations.isNotEmpty ||
      _uncertainGuestOperations.isNotEmpty ||
      _taskTargets.isNotEmpty ||
      tasks.any(
        (task) =>
            task.outcome == OperationOutcome.running ||
            task.outcome == OperationOutcome.unknown,
      );

  RejectedConnectionScope? get rejectedConnectionRecoveryScope {
    final profile = active;
    final configuration = _offlineCacheScope;
    if (_disposed ||
        !_foreground ||
        connecting ||
        refreshing ||
        _authRejectedGeneration != _generation ||
        profile == null ||
        configuration == null ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        _deletingProfiles.contains(profile.id) ||
        _scheduledCredentialDispatch.containsKey(profile.id) ||
        _credentialRecoveryNeedsReopen.contains(profile.id) ||
        repository.hasUnconfirmedCredentialReplacement(profile.id) ||
        !identical(configuration, repository.offlineCacheScope(profile.id)) ||
        _hasUnsettledCredentialRecoveryOperation) {
      return null;
    }
    final matches = repository
        .readProfiles()
        .where((saved) => saved.id == profile.id)
        .toList(growable: false);
    if (matches.length != 1 ||
        matches.single.endpoint != profile.endpoint ||
        matches.single.allowInvalidCertificates !=
            profile.allowInvalidCertificates) {
      return null;
    }
    return (
      profileId: profile.id,
      endpoint: profile.endpoint,
      allowInvalidCertificates: profile.allowInvalidCertificates,
      securityConfiguration: configuration,
      generation: _generation,
      networkEpoch: _networkEpoch,
      authEpoch: _offlineAuthEpoch,
      foregroundEpoch: _foregroundEpoch,
    );
  }

  /// The credential-only pathway is available only after a current observed
  /// PVE 401. Permission denial, network loss, and an unreadable local slot
  /// do not authorize opening a replacement review.
  RejectedConnectionRecovery? beginRejectedConnectionRecovery(
    RejectedConnectionScope expected,
  ) {
    final profile = active;
    if (profile == null ||
        _savingRejectedCredential != null ||
        expected != rejectedConnectionRecoveryScope) {
      return null;
    }
    late final RejectedConnectionRecovery review;
    review = RejectedConnectionRecovery(
      scope: expected,
      currentScope: () => rejectedConnectionRecoveryScope,
      open: (_, candidate) {
        // Scope matches synchronously immediately before invoking this factory.
        final gateway = _factory(profile, candidate);
        return (
          version: gateway.version,
          inventory: () async {
            final observed = await gateway.inventory();
            if (observed.malformedGuestRecords != 0) {
              throw const PveFailure('Could not verify replacement inventory.');
            }
          },
          close: gateway.close,
        );
      },
      store: (scope, candidate, permit) async {
        if (_savingRejectedCredential != null ||
            rejectedConnectionRecoveryScope != scope) {
          return CredentialReplacementStoreOutcome.notDispatched;
        }
        _savingRejectedCredential = scope;
        try {
          final result = await repository.replaceRejectedCredential(
            scope,
            candidate,
            permit,
          );
          if (permit.dispatched) {
            _finishRejectedCredentialReplacement(
              scope,
              profile,
              candidate,
              result,
              review,
            );
          }
          return result;
        } finally {
          _savingRejectedCredential = null;
        }
      },
    );
    return review;
  }

  void _finishRejectedCredentialReplacement(
    RejectedConnectionScope scope,
    ConnectionProfile profile,
    ApiCredentials candidate,
    CredentialReplacementStoreOutcome result,
    RejectedConnectionRecovery review,
  ) {
    // A permitted platform write may finish after the operator switched
    // profiles. Do not rebind or present its outcome on the new connection.
    if (_disposed ||
        active?.id != scope.profileId ||
        active?.endpoint != scope.endpoint ||
        active?.allowInvalidCertificates != scope.allowInvalidCertificates ||
        _generation != scope.generation ||
        !identical(_offlineCacheScope, scope.securityConfiguration)) {
      return;
    }
    final canRebind =
        result == CredentialReplacementStoreOutcome.saved &&
        !review.retired &&
        _foreground &&
        scope.foregroundEpoch == _foregroundEpoch &&
        scope.networkEpoch == _networkEpoch &&
        scope.authEpoch == _offlineAuthEpoch &&
        !_hasUnsettledCredentialRecoveryOperation;
    final rejected = _gateway;
    _gateway = null;
    _gatewayValidated = false;
    _coldTransportRetry = false;
    _generation++;
    _offlineAuthEpoch++;
    _authRejectedGeneration = null;
    _offlineCacheScope = repository.offlineCacheScope(scope.profileId);
    _pollTimer?.cancel();
    _autoRefreshTimer?.cancel();
    _inventoryExpiryTimer?.cancel();
    _refreshFuture = null;
    refreshing = false;
    _interruptThresholdSamples();
    _clearHealthWidget();
    inventory = null;
    cachedOverview = null;
    cachedInventory = null;
    _storageComparisonLifetime = null;
    storages = [];
    serverTasks = [];
    _retireBackupTaskWindow();
    _retainedServerTaskIncidents = const <CockpitIncident>[];
    storageMessage = null;
    serverTaskMessage = null;
    inventoryWarning = null;
    // Keep the exact active profile, options, tracked local history and every
    // action fence. This path never calls activate() or any scheduler method.
    try {
      rejected?.close();
    } catch (_) {
      // The previous gateway is detached regardless of transport cleanup.
    }
    if (canRebind) {
      try {
        _gateway = _factory(profile, candidate);
        _gatewayValidated = true; // Verified by the exact prior reads.
      } catch (_) {
        _gateway = null;
      }
    }
    _requiresRecovery = true;
    if (_gatewayValidated) {
      _credentialRecoveryNeedsReopen.remove(scope.profileId);
      _awaitingExplicitCredentialRefresh = (
        profileId: scope.profileId,
        generation: _generation,
        configuration: _offlineCacheScope!,
      );
    } else {
      _credentialRecoveryNeedsReopen.add(scope.profileId);
      _awaitingExplicitCredentialRefresh = null;
    }
    message = _gatewayValidated
        ? 'Replacement token saved. Refresh to load current inventory.'
        : switch (result) {
            CredentialReplacementStoreOutcome.saved =>
              'Replacement token saved. Reopen VirtHelm to verify the connection.',
            CredentialReplacementStoreOutcome.notSaved =>
              'The replacement token was not saved. Reopen VirtHelm to check the current connection.',
            _ =>
              'Could not confirm the saved token. Reopen VirtHelm to check the current connection.',
          };
    _notify();
  }

  SavedCredentialObservation? observeSavedCredential(String profileId) {
    final observation = (
      profileId: profileId,
      generation: _generation,
      configuration: repository.offlineCacheScope(profileId),
    );
    return savedCredentialObservationCurrent(observation) ? observation : null;
  }

  bool savedCredentialObservationCurrent(
    SavedCredentialObservation observation,
  ) =>
      !_disposed &&
      _generation == observation.generation &&
      !_deletingProfiles.contains(observation.profileId) &&
      !_credentialRecoveryBlocksResume(observation.profileId) &&
      identical(
        repository.offlineCacheScope(observation.profileId),
        observation.configuration,
      );

  Future<ApiCredentials?> readObservedSavedCredential(
    SavedCredentialObservation observation,
  ) async {
    void check() => _checkSavedCredentialContext(
      observation.profileId,
      observation.configuration,
      observation.generation,
    );
    check();
    final credential = await repository.vault.retrieve(observation.profileId);
    check();
    if (credential == null || !credential.isValid) {
      repository.retireSavedOfflineCounts(observation.profileId);
    }
    return credential;
  }

  /// Reserve only the pending dispatch of an explicitly initiated local
  /// scheduler configuration, not its independent background execution.
  VoidCallback? beginScheduledCredentialDispatch(
    SavedCredentialObservation observation,
  ) {
    final id = observation.profileId;
    if (!savedCredentialObservationCurrent(observation) ||
        _scheduledCredentialDispatch.containsKey(id)) {
      return null;
    }
    final operation = Object();
    _scheduledCredentialDispatch[id] = operation;
    return () {
      if (identical(_scheduledCredentialDispatch[id], operation)) {
        _scheduledCredentialDispatch.remove(id);
        _notify();
      }
    };
  }

  void _checkSavedCredentialContext(
    String profileId,
    Object configuration,
    int generation, {
    bool deleting = false,
  }) {
    if (!deleting) _checkConnectionSetup(generation);
    final valid = deleting
        // A deliberate deletion is bound to the exact saved slot, not to
        // which other profile happens to be selected while I/O is pending.
        ? !_disposed &&
              !_credentialRecoveryBlocksResume(profileId) &&
              identical(repository.offlineCacheScope(profileId), configuration)
        : savedCredentialObservationCurrent((
            profileId: profileId,
            generation: generation,
            configuration: configuration,
          ));
    if (!valid) {
      throw const PveFailure(
        'Saved credential recovery is pending or changed. Check the connection before proceeding.',
      );
    }
  }

  Future<ConnectionCheckResult> verifyConnectionConfiguration({
    required String name,
    required String address,
    String tokenId = '',
    String secret = '',
    bool allowInvalidCertificates = false,
    String? existingProfileId,
  }) async {
    if (_disposed) throw const PveFailure('Connection check canceled.');
    if (connecting) {
      throw const PveFailure('A connection is already being checked.');
    }

    final generation = _generation;
    final credentialScope = existingProfileId == null
        ? null
        : repository.offlineCacheScope(existingProfileId);
    void check() {
      if (existingProfileId != null && credentialScope != null) {
        _checkSavedCredentialContext(
          existingProfileId,
          credentialScope,
          generation,
        );
      } else {
        _checkConnectionSetup(generation);
      }
    }

    check();
    ConnectionProfile profile;
    ApiCredentials? credential;
    SavedCredentialObservation? exactSavedObservation;
    void noteSavedAuthenticationLoss() {
      final exact = exactSavedObservation;
      if (exact != null && savedCredentialObservationCurrent(exact)) {
        repository.retireSavedOfflineCounts(exact.profileId);
      }
    }

    if (existingProfileId == null) {
      profile = ConnectionProfile.create(
        name: name,
        address: address,
        allowInvalidCertificates: allowInvalidCertificates,
      );
      credential = ApiCredentials(tokenId: tokenId.trim(), secret: secret);
    } else {
      final matches = repository.readProfiles().where(
        (item) => item.id == existingProfileId,
      );
      if (matches.isEmpty) {
        throw const PveFailure('Connection no longer exists.');
      }
      final existing = matches.first;
      final normalizedName = name.trim();
      if (normalizedName.isEmpty) {
        throw const FormatException('Enter a profile name.');
      }
      profile = ConnectionProfile(
        id: existing.id,
        name: normalizedName,
        endpoint: normalizePveEndpoint(address),
        allowInvalidCertificates: allowInvalidCertificates,
        lastServerVersion: existing.lastServerVersion,
      );
      final tokenChanged = tokenId.trim().isNotEmpty || secret.isNotEmpty;
      if (!tokenChanged &&
          profile.endpoint == existing.endpoint &&
          profile.allowInvalidCertificates ==
              existing.allowInvalidCertificates) {
        exactSavedObservation = (
          profileId: existing.id,
          generation: generation,
          configuration: credentialScope!,
        );
      }
      credential = tokenChanged
          ? ApiCredentials(tokenId: tokenId.trim(), secret: secret)
          : await readObservedSavedCredential((
              profileId: existing.id,
              generation: generation,
              configuration: credentialScope!,
            ));
      if (credential == null) {
        noteSavedAuthenticationLoss();
        throw const PveFailure(
          'Saved token unavailable. Enter a replacement token to check this connection.',
        );
      }
    }

    if (!credential.isValid) {
      throw const FormatException(
        'Enter both a valid token ID (user@realm!token-name) and token secret.',
      );
    }

    check();
    if (connecting) {
      throw const PveFailure('A connection is already being checked.');
    }
    connecting = true;
    _notify();
    try {
      final result = await _checkConnectionCandidate(
        profile,
        credential,
        check,
      );
      if (result.inventoryStatus == 401) noteSavedAuthenticationLoss();
      return result;
    } on PveFailure catch (error) {
      if (error.status == 401) noteSavedAuthenticationLoss();
      rethrow;
    } finally {
      connecting = false;
      _notify();
    }
  }

  Future<ConnectionCheckResult> testSavedConnection(String profileId) async {
    if (_disposed) throw const PveFailure('Connection check canceled.');
    if (connecting) {
      throw const PveFailure('A connection is already being checked.');
    }
    final generation = _generation;
    final credentialScope = repository.offlineCacheScope(profileId);
    void check() =>
        _checkSavedCredentialContext(profileId, credentialScope, generation);
    void retireKnownLoss() {
      if (savedCredentialObservationCurrent((
        profileId: profileId,
        generation: generation,
        configuration: credentialScope,
      ))) {
        repository.retireSavedOfflineCounts(profileId);
      }
    }

    check();
    final matches = repository.readProfiles().where(
      (profile) => profile.id == profileId,
    );
    if (matches.isEmpty) {
      throw const PveFailure('Connection no longer exists.');
    }
    final profile = matches.first;
    final credential = await readObservedSavedCredential((
      profileId: profile.id,
      generation: generation,
      configuration: credentialScope,
    ));
    check();
    if (connecting) {
      throw const PveFailure('A connection is already being checked.');
    }
    if (credential == null || !credential.isValid) {
      retireKnownLoss();
      throw const PveFailure(
        'Saved token unavailable. Edit this connection and enter a replacement token.',
      );
    }

    connecting = true;
    _notify();
    try {
      final result = await _checkConnectionCandidate(
        profile,
        credential,
        check,
      );
      if (result.inventoryStatus == 401) retireKnownLoss();
      final observed = profile.withServerVersion(result.serverVersion);
      if (observed.lastServerVersion != profile.lastServerVersion) {
        try {
          await repository.updateMetadata(
            observed,
            expectedCredentialScope: credentialScope,
          );
          check();
          if (!_disposed && generation == _generation) {
            profiles = repository.readProfiles();
            if (active?.id == observed.id) active = observed;
            _notify();
          }
        } catch (_) {
          // Verification remains valid even if display-only version metadata
          // cannot be refreshed locally.
        }
      }
      check();
      return result;
    } on PveFailure catch (error) {
      if (error.status == 401) retireKnownLoss();
      rethrow;
    } finally {
      connecting = false;
      _notify();
    }
  }

  Future<ConnectionCheckResult> _checkConnectionCandidate(
    ConnectionProfile profile,
    ApiCredentials credential,
    void Function() check,
  ) async {
    PveGateway? candidate;
    try {
      check();
      candidate = _factory(profile, credential);
      final serverVersion = normalizeServerVersion(await candidate.version());
      check();
      try {
        final snapshot = await candidate.inventory();
        check();
        return ConnectionCheckResult(
          serverVersion: serverVersion,
          inventoryAccessible: true,
          certificateVerificationEnabled: !profile.allowInvalidCertificates,
          nodeCount: snapshot.nodes.length,
          guestCount: snapshot.guests.length,
        );
      } on PveFailure catch (error) {
        check();
        if (error.status == 401 || error.status == 403) {
          return ConnectionCheckResult(
            serverVersion: serverVersion,
            inventoryAccessible: false,
            certificateVerificationEnabled: !profile.allowInvalidCertificates,
            inventoryMessage: error.message,
            inventoryStatus: error.status,
          );
        }
        rethrow;
      }
    } finally {
      candidate?.close();
    }
  }

  Future<void> connect({
    required String name,
    required String address,
    required String tokenId,
    required String secret,
    bool allowInvalidCertificates = false,
  }) => repository.guardProfileEdit(() async {
    if (_disposed) throw const PveFailure('Connection setup canceled.');
    if (connecting) {
      throw const PveFailure('A connection is already being checked.');
    }
    final generation = _generation;
    final previousActiveId = repository.activeId;
    final profile = ConnectionProfile.create(
      name: name,
      address: address,
      allowInvalidCertificates: allowInvalidCertificates,
    );
    final credential = ApiCredentials(tokenId: tokenId.trim(), secret: secret);
    if (!credential.isValid) {
      throw const FormatException('Token ID must be user@realm!token-name.');
    }
    connecting = true;
    _notify();
    PveGateway? candidate;
    try {
      candidate = _factory(profile, credential);
      final serverVersion = await candidate.version();
      _checkConnectionSetup(generation);
      await candidate.inventory(); // A valid token must also access inventory.
      _checkConnectionSetup(generation);
      final validatedProfile = profile.withServerVersion(serverVersion);
      await repository.save(validatedProfile, credential);
      if (_disposed) {
        await _rollbackCanceledConnection(profile.id, previousActiveId);
        throw const PveFailure('Connection setup canceled.');
      }
      profiles = repository.readProfiles();
      if (generation == _generation) {
        await activate(validatedProfile, knownServerVersion: serverVersion);
      } else {
        // Saving may finish after the operator has switched connections. Keep
        // their selection, but retain the newly saved profile for later use.
        await repository.setActive(active?.id);
        throw const PveFailure(
          'Connection saved, but the active connection changed.',
        );
      }
    } finally {
      candidate?.close();
      connecting = false;
      _notify();
    }
  });

  Future<void> updateConnection({
    required String profileId,
    required String name,
    required String address,
    String tokenId = '',
    String secret = '',
    bool allowInvalidCertificates = false,
  }) => repository.guardProfileEdit(() async {
    if (_disposed) throw const PveFailure('Connection update canceled.');
    if (connecting) {
      throw const PveFailure('A connection is already being checked.');
    }
    final generation = _generation;
    final credentialScope = repository.offlineCacheScope(profileId);
    void check() =>
        _checkSavedCredentialContext(profileId, credentialScope, generation);
    check();
    final matches = repository.readProfiles().where(
      (profile) => profile.id == profileId,
    );
    if (matches.isEmpty) {
      throw const PveFailure('Connection no longer exists.');
    }
    final existing = matches.first;
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw const FormatException('Enter a profile name.');
    }
    final profile = ConnectionProfile(
      id: existing.id,
      name: normalizedName,
      endpoint: normalizePveEndpoint(address),
      allowInvalidCertificates: allowInvalidCertificates,
      lastServerVersion: existing.lastServerVersion,
    );
    final tokenChanged = tokenId.trim().isNotEmpty || secret.isNotEmpty;
    repository.retireSavedOfflineCounts(profileId);
    final storedCredentials = await readObservedSavedCredential((
      profileId: existing.id,
      generation: generation,
      configuration: credentialScope,
    ));
    check();
    if (connecting) {
      throw const PveFailure('A connection is already being checked.');
    }
    final credential = tokenChanged
        ? ApiCredentials(tokenId: tokenId.trim(), secret: secret)
        : storedCredentials;
    if (credential == null) {
      throw const PveFailure(
        'Saved token unavailable. Enter a replacement token to update this connection.',
      );
    }
    if (!credential.isValid) {
      throw const FormatException(
        'Enter both a valid token ID (user@realm!token-name) and token secret, or leave both blank to keep the saved token.',
      );
    }

    connecting = true;
    _notify();
    PveGateway? candidate;
    try {
      check();
      candidate = _factory(profile, credential);
      final serverVersion = await candidate.version();
      check();
      await candidate.inventory();
      check();
      final validatedProfile = profile.withServerVersion(serverVersion);
      try {
        await _backgroundCheckScheduler.disable(existing.id, clearPolicy: true);
      } on BackgroundCheckException {
        throw const PveFailure(
          'Could not clear scheduled checks before updating this connection.',
        );
      }
      check();
      if (tokenChanged) {
        await repository.update(
          validatedProfile,
          credential,
          expectedCredentialScope: credentialScope,
        );
      } else {
        await repository.updateConfigurationMetadata(
          validatedProfile,
          expectedCredentialScope: credentialScope,
        );
      }
      if (_disposed) {
        throw const PveFailure(
          'Connection update completed after app shutdown.',
        );
      }
      profiles = repository.readProfiles();
      if (generation == _generation && active?.id == profile.id) {
        await activate(validatedProfile, knownServerVersion: serverVersion);
      } else {
        _notify();
      }
    } finally {
      candidate?.close();
      connecting = false;
      _notify();
    }
  });

  void _checkConnectionSetup(int generation) {
    if (_disposed || generation != _generation) {
      throw const PveFailure('Connection changed; setup canceled.');
    }
  }

  Future<void> _rollbackCanceledConnection(
    String profileId,
    String? previousActiveId,
  ) async {
    try {
      await repository.delete(profileId);
    } catch (_) {
      // Failing closed is preferable to reviving a disposed controller. A
      // subsequent launch will surface any incomplete local credential state.
      return;
    }
    try {
      final remaining = repository.readProfiles();
      if (previousActiveId == null ||
          remaining.any((profile) => profile.id == previousActiveId)) {
        await repository.setActive(previousActiveId);
      }
    } catch (_) {
      // Rollback is best-effort after the newly-created credential is removed.
    }
  }

  Future<void> activate(
    ConnectionProfile profile, {
    String? knownServerVersion,
  }) async {
    if (_disposed ||
        _deletingProfiles.contains(profile.id) ||
        _credentialRecoveryBlocksResume(profile.id)) {
      return;
    }
    _awaitingExplicitCredentialRefresh = null;
    _clearHealthWidget();
    final generation = ++_generation;
    _pollTimer?.cancel();
    _autoRefreshTimer?.cancel();
    _inventoryExpiryTimer?.cancel();
    _refreshFuture = null;
    _gateway?.close();
    _gateway = null;
    _gatewayValidated = false;
    _coldTransportRetry = false;
    active = profile;
    _offlineCacheScope = repository.offlineCacheScope(profile.id);
    offlineOverviewEnabled = repository.offlineOverviewEnabled(profile.id);
    offlineInventoryEnabled = repository.offlineInventoryEnabled(profile.id);
    cachedOverview = null;
    cachedInventory = null;
    _favoriteNodes = Set.unmodifiable(repository.readNodeFavorites(profile.id));
    _favoriteGuests = Set.unmodifiable(
      repository.readGuestFavorites(profile.id),
    );
    guestSavedViews = repository.readGuestViews(profile.id);
    thresholdAlertRules = repository.readThresholdAlertRules(profile.id);
    final savedHistory = repository.readIncidentHistorySnapshot(profile.id);
    incidentHistory = savedHistory.entries;
    _historyHandoffReadable = savedHistory.usableForHandoff;
    foregroundNotificationPolicy = repository.readForegroundNotificationPolicy(
      profile.id,
    );
    _lastForegroundNotificationAt = repository.readLastForegroundNotificationAt(
      profile.id,
    );
    final storedMaintenanceUntil = repository
        .readIncidentNotificationMaintenanceUntil(profile.id);
    try {
      incidentNotificationMaintenanceUntil = validateIncidentMaintenanceUntil(
        storedMaintenanceUntil,
      );
    } on FormatException {
      incidentNotificationMaintenanceUntil = null;
    }
    unawaited(
      _applyIncidentMaintenanceNative(
        profile.id,
        incidentNotificationMaintenanceUntil,
      ),
    );
    _retireForegroundEvidenceWindow();
    _thresholdAlertEngine.clear();
    _incidentTriage.clear();
    inventory = null;
    tasks.clear();
    _storageComparisonLifetime = null;
    storages = [];
    serverTasks = [];
    _retireBackupTaskWindow();
    _retainedServerTaskIncidents = const <CockpitIncident>[];
    storageMessage = null;
    serverTaskMessage = null;
    inventoryWarning = null;
    _pendingGuestOperations.clear();
    _uncertainGuestOperations.clear();
    _taskTargets.clear();
    _powerActionTargets.clear();
    _reconcilingPowerTasks.clear();
    _haMigrationDestinations.clear();
    message = null;
    refreshing = false;
    _notify();
    try {
      await _syncScheduledThresholdRules(profile);
    } on BackgroundCheckException {
      // Fail-closed helper already disables the schedule. Foreground
      // connection activation remains independent from optional monitoring.
    }
    if (generation != _generation || _disposed) return;
    if (deviceNetworkState == DeviceNetworkState.unavailable) {
      cachedOverview = repository.readOfflineOverview(profile.id);
      cachedInventory = repository.readOfflineInventory(profile.id);
      _notify();
      return;
    }
    try {
      final credentials = await repository.vault.retrieve(profile.id);
      if (generation != _generation || _disposed) return;
      if (credentials == null || !credentials.isValid) {
        repository.retireSavedOfflineCounts(profile.id);
        throw const PveFailure(
          'Saved token unavailable. Remove and add this connection again.',
        );
      }
      final gateway = _factory(profile, credentials);
      _gateway = gateway;
      _notify();
      if (generation != _generation || _disposed) return;
      final serverVersion = knownServerVersion ?? await gateway.version();
      if (generation != _generation || _disposed) return;
      final observedProfile = profile.withServerVersion(serverVersion);
      active = observedProfile;
      if (profile.lastServerVersion != observedProfile.lastServerVersion) {
        try {
          await repository.updateMetadata(observedProfile);
          if (generation != _generation || _disposed) return;
          profiles = repository.readProfiles();
        } catch (_) {
          // Version metadata is useful but not credential-sensitive. Keep the
          // live observed version in memory even if local metadata cannot be
          // refreshed; the connection itself may still be used safely.
        }
      }
      await repository.setActive(profile.id);
      if (generation != _generation || _disposed) return;
      _gatewayValidated = true;
      _notify();
      await refresh();
      if (generation == _generation && _foreground) {
        _startPolling();
        _scheduleAutoRefresh();
      }
    } catch (e) {
      if (generation == _generation) {
        _gateway?.close();
        _gateway = null;
        _gatewayValidated = false;
        _coldTransportRetry =
            e is PveFailure && e.status == null && e.transportFailure != null;
        inventory = null;
        final canUseOffline =
            deviceNetworkState == DeviceNetworkState.unavailable ||
            _coldTransportRetry;
        cachedOverview = canUseOffline
            ? repository.readOfflineOverview(profile.id)
            : null;
        cachedInventory = canUseOffline
            ? repository.readOfflineInventory(profile.id)
            : null;
        if (generation != _generation || _disposed) return;
        message = e is PveFailure ? e.message : 'Could not open connection.';
        if (e is PveFailure && e.status == 401) {
          await _clearOfflineAfterAuth(generation);
        } else {
          _notify();
        }
      }
    }
  }

  /// A deliberate refresh can reopen a connection whose version read timed out.
  /// Background/internal refresh never starts a new connection.
  Future<void> refreshManually() {
    final profile = active;
    final pending = _awaitingExplicitCredentialRefresh;
    if (pending != null) {
      final foreground = _foregroundEpoch;
      final network = _networkEpoch;
      final auth = _offlineAuthEpoch;
      bool current() =>
          _foreground &&
          !_disposed &&
          pending == _awaitingExplicitCredentialRefresh &&
          active?.id == pending.profileId &&
          _generation == pending.generation &&
          foreground == _foregroundEpoch &&
          network == _networkEpoch &&
          auth == _offlineAuthEpoch &&
          identical(
            repository.offlineCacheScope(pending.profileId),
            pending.configuration,
          );
      if (!current()) return Future<void>.value();
      return _refresh(ownsCredentialRefresh: current);
    }
    if (profile != null && canRetryConnection) return activate(profile);
    return refresh();
  }

  Future<void> refresh() => _refresh();

  Future<void> _refresh({bool Function()? ownsCredentialRefresh}) {
    final profileId = active?.id;
    if (_disposed ||
        (profileId != null && _credentialRecoveryBlocksResume(profileId)) ||
        (_awaitingExplicitCredentialRefresh != null &&
            ownsCredentialRefresh?.call() != true) ||
        !_gatewayValidated ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      return Future<void>.value();
    }
    final current = _refreshFuture;
    if (current != null) return current;
    late final Future<void> future;
    future = _refreshOnce(ownsCredentialRefresh: ownsCredentialRefresh)
        .whenComplete(() {
          if (identical(_refreshFuture, future)) _refreshFuture = null;
          if (ownsCredentialRefresh?.call() == true &&
              !_requiresRecovery &&
              inventory != null &&
              message == null) {
            _awaitingExplicitCredentialRefresh = null;
            _scheduleInventoryExpiry();
            _scheduleAutoRefresh();
            _notify();
          }
        });
    _refreshFuture = future;
    return future;
  }

  Future<void> _refreshOnce({bool Function()? ownsCredentialRefresh}) async {
    final gateway = _gateway;
    bool stillOwnsCredentialRefresh() => ownsCredentialRefresh?.call() ?? true;
    if (_disposed || gateway == null || !stillOwnsCredentialRefresh()) return;
    final generation = _generation;
    final networkEpoch = _networkEpoch;
    final authEpoch = _offlineAuthEpoch;
    final foregroundEpoch = _foregroundEpoch;
    bool canUseForegroundEvidence() =>
        _foreground && foregroundEpoch == _foregroundEpoch && isInventoryFresh;
    final profileId = active?.id;
    // An earlier request can still refresh live inventory after local erasure,
    // but only a request started after that erasure may repopulate the caches.
    final cacheRevision = profileId == null
        ? null
        : repository.offlineCacheRevision(profileId);
    _retireForegroundEvidenceWindow();
    final haInventorySession = haStatusSession;
    _haLocationInventory = null;
    _retireBackupTaskWindow();
    _storageComparisonLifetime = null;
    refreshing = true;
    _notify();
    try {
      final next = await gateway.inventory();
      if (!stillOwnsCredentialRefresh() ||
          generation != _generation ||
          networkEpoch != _networkEpoch ||
          authEpoch != _offlineAuthEpoch ||
          _disposed ||
          deviceNetworkState == DeviceNetworkState.unavailable) {
        return;
      }
      inventory = next;
      if (_foreground && foregroundEpoch == _foregroundEpoch) {
        _startForegroundEvidenceWindow(next);
        if (gateway is BackupScheduleGateway) {
          _startBackupTaskWindowLifetime(next);
        }
      }
      _inventoryCacheRevision = cacheRevision;
      _inventoryRevision++;
      if (haInventorySession != null && haStatusSession == haInventorySession) {
        _haLocationInventory = (
          session: haInventorySession,
          revision: _inventoryRevision,
          ref: WeakReference(next),
          at: _inventoryClock(),
          elapsed: Stopwatch()..start(),
        );
      }
      // A read spanning a lock or background event must not be shared at resume.
      _widgetObservationEpoch = AndroidHealthWidget.canSummarize(next)
          ? foregroundEpoch
          : null;
      cachedOverview = null;
      cachedInventory = null;
      message = null;
      inventoryWarning = next.malformedGuestRecords == 0
          ? null
          : 'Ignored ${next.malformedGuestRecords} malformed guest record(s). '
                'Guest mutations are disabled until a clean inventory refresh.';
      _scheduleInventoryExpiry();
      final nodes = next.nodes.map((node) => node.name).toList(growable: false);
      final supplementalObservation = _currentInventoryObservation;
      await Future.wait<void>([
        _loadStorage(
          gateway,
          nodes,
          supplementalObservation,
          foregroundEpoch: foregroundEpoch,
          lifetime: _InventoryWindowLifetime(next, _inventoryClock()),
        ),
        _loadServerTasks(
          gateway,
          nodes,
          supplementalObservation,
          foregroundEpoch: foregroundEpoch,
        ),
      ]);
      if (!stillOwnsCredentialRefresh() ||
          generation != _generation ||
          networkEpoch != _networkEpoch ||
          authEpoch != _offlineAuthEpoch ||
          _disposed) {
        return;
      }
      // Do not turn a network-presence hint into authorization. A completed
      // clean authenticated read is the only way to restore live writes.
      if (message == null &&
          deviceNetworkState != DeviceNetworkState.unavailable) {
        _requiresRecovery = false;
        _authRejectedGeneration = null;
      }
      if (canUseForegroundEvidence()) {
        _evaluateThresholdAlerts();
      } else {
        _interruptThresholdSamples();
      }
      // Bind both writes to the same authenticated observation, including
      // when waiting for the counts write yields to a connection change.
      if (profileId != null &&
          message == null &&
          next.malformedGuestRecords == 0) {
        final guard = _offlineCacheWriteGuard(profileId, next);
        if (offlineOverviewEnabled && guard()) {
          try {
            await repository.saveOfflineOverview(
              profileId,
              OfflineOverview.fromInventory(next),
              canWrite: guard,
            );
          } catch (_) {
            // Optional cache I/O cannot block normal live reads.
          }
        }
        if (offlineInventoryEnabled && guard()) {
          try {
            final snapshot = OfflineInventorySnapshot.fromInventory(next);
            if (snapshot == null) {
              await repository.clearOfflineInventory(
                profileId,
                canWrite: guard,
              );
            } else {
              await repository.saveOfflineInventory(
                profileId,
                snapshot,
                canWrite: guard,
              );
            }
          } catch (_) {
            // Optional display data never changes live authorization.
          }
        }
      }
      if (generation == _generation &&
          networkEpoch == _networkEpoch &&
          authEpoch == _offlineAuthEpoch &&
          !_disposed &&
          canUseForegroundEvidence()) {
        // Only a complete authenticated snapshot can move missing signals
        // into the local earlier-observations timeline. Scheduled evidence is
        // correlated only to incidents that this same unlocked foreground
        // session can identify; opaque background hashes never create health.
        final triageComplete =
            message == null &&
            inventoryWarning == null &&
            storageMessage == null &&
            serverTaskMessage == null;
        final correlationCandidates = incidents;
        final scheduledObservations = profileId == null
            ? const <String, DateTime>{}
            : await _scheduledIncidentEvidence(
                profileId: profileId,
                generation: generation,
                observed: correlationCandidates,
              );
        if (!stillOwnsCredentialRefresh() ||
            generation != _generation ||
            networkEpoch != _networkEpoch ||
            authEpoch != _offlineAuthEpoch ||
            _disposed ||
            !canUseForegroundEvidence()) {
          return;
        }
        final currentObserved = incidents;
        final observedAt = DateTime.now().toUtc();
        _incidentTriage.observe(
          currentObserved,
          complete: triageComplete,
          now: observedAt,
        );
        final newOccurrences = _captureIncidentHistory(
          complete: triageComplete,
          observedAt: observedAt,
          scheduledObservations: scheduledObservations,
        );
        if (profileId != null && newOccurrences.isNotEmpty) {
          unawaited(
            _maybeDeliverForegroundIncidentNotification(
              newOccurrences,
              profileId: profileId,
              generation: generation,
            ),
          );
        }
      }
    } catch (e) {
      if (!stillOwnsCredentialRefresh() ||
          generation != _generation ||
          networkEpoch != _networkEpoch ||
          authEpoch != _offlineAuthEpoch ||
          _disposed) {
        return;
      }
      _interruptThresholdSamples();
      message = e is PveFailure ? e.message : 'Unable to refresh inventory.';
      if (e is PveFailure && e.status == 401) {
        await _clearOfflineAfterAuth(generation);
      } else if (inventory == null &&
          e is PveFailure &&
          e.transportFailure != null &&
          profileId != null) {
        cachedOverview = repository.readOfflineOverview(profileId);
        cachedInventory = repository.readOfflineInventory(profileId);
      }
      // Last live result remains stale; offline observations never authorize
      // writes, detail reads, or a claim that the server is currently healthy.
    } finally {
      if (generation == _generation) {
        refreshing = false;
        _scheduleInventoryExpiry();
        _notify();
      }
    }
  }

  Future<void> _loadStorage(
    PveGateway gateway,
    List<String> nodes,
    _InventoryObservation observation, {
    required int foregroundEpoch,
    required _InventoryWindowLifetime lifetime,
  }) async {
    bool current() => _isCurrentInventoryObservation(observation);
    if (!current()) return;
    try {
      final result = await gateway.storageOverview(nodes);
      if (!current()) return;
      storages = result.values;
      _storageObservation = observation;
      _observedStorageRows = result.values;
      _storageComparisonLifetime =
          _foreground && _foregroundEpoch == foregroundEpoch ? lifetime : null;
      storageMessage = _sectionWarning(result, 'storage data');
      _storageComparisonCoverage = storageMessage;
    } on PveFailure catch (error) {
      if (!current()) return;
      storageMessage =
          'Storage overview could not be refreshed. Previously shown data may be stale.';
      if (error.status == 401) {
        message = error.message;
        await _clearOfflineAfterAuth(observation.generation);
      }
    } catch (_) {
      if (!current()) return;
      storageMessage =
          'Storage overview could not be refreshed. Previously shown data may be stale.';
    }
  }

  Future<void> _loadServerTasks(
    PveGateway gateway,
    List<String> nodes,
    _InventoryObservation observation, {
    required int foregroundEpoch,
  }) async {
    final observedInventory = inventory;
    final backupLifetime = _backupTaskWindowLifetime;
    bool current() =>
        observedInventory != null &&
        identical(observedInventory, inventory) &&
        _isCurrentInventoryObservation(observation);
    if (!current()) return;
    try {
      final result = await gateway.recentTasks(nodes);
      if (!current()) return;
      if (result.complete) {
        _retainedServerTaskIncidents = const <CockpitIncident>[];
      } else {
        final retained =
            <String, CockpitIncident>{
              for (final incident in _retainedServerTaskIncidents)
                incident.key: incident,
              for (final incident in failedServerTaskIncidents(serverTasks))
                incident.key: incident,
            }.values.toList()..sort(
              (left, right) => right.observedAt.compareTo(left.observedAt),
            );
        _retainedServerTaskIncidents = List<CockpitIncident>.unmodifiable(
          retained.take(60),
        );
      }
      serverTasks = result.values;
      serverTaskMessage = _sectionWarning(result, 'server task history');
      final readAt = _inventoryClock();
      final remaining = backupLifetime?.remaining(readAt, _inventoryFreshFor);
      if (backupLifetime != null &&
          identical(_backupTaskWindowLifetime, backupLifetime) &&
          identical(backupLifetime.inventory, observedInventory) &&
          _foreground &&
          foregroundEpoch == _foregroundEpoch) {
        if (remaining == null) {
          _retireBackupTaskWindow();
          return;
        }
        _acceptedServerTaskWindow = _AcceptedServerTaskWindow(
          lifetime: backupLifetime,
          observation: observation,
          foregroundEpoch: foregroundEpoch,
          readAt: readAt,
          history: result,
        );
      }
    } on PveFailure catch (error) {
      if (!current()) return;
      serverTaskMessage = _staleTaskHistory;
      if (error.status == 401) {
        message = error.message;
        await _clearOfflineAfterAuth(observation.generation);
      }
    } catch (_) {
      if (!current()) return;
      serverTaskMessage = _staleTaskHistory;
    } finally {
      if (identical(_backupTaskWindowLifetime, backupLifetime) &&
          _acceptedServerTaskWindow == null) {
        _retireBackupTaskWindow();
      }
    }
  }

  static const _staleTaskHistory =
      'Recent server tasks are not current. Refresh the connection to check again.';

  String? _sectionWarning<T>(ReadCollection<T> result, String label) {
    if (result.complete) return null;
    final details = <String>[];
    if (result.permissionDeniedNodes > 0) {
      details.add('${result.permissionDeniedNodes} node(s) denied access');
    }
    if (result.failedNodes > 0) {
      details.add('${result.failedNodes} node(s) unavailable');
    }
    if (result.malformedRecords > 0) {
      details.add('${result.malformedRecords} malformed record(s) ignored');
    }
    if (result.omittedRecords > 0) {
      details.add('${result.omittedRecords} record(s) beyond local limits');
    }
    final detail = details.join(', ');
    return result.values.isEmpty
        ? 'Could not load $label ($detail).'
        : 'Some $label is unavailable ($detail).';
  }

  bool get isInventoryFresh {
    if (_disposed ||
        _awaitingExplicitCredentialRefresh != null ||
        _requiresRecovery ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        inventory == null ||
        message != null) {
      return false;
    }
    final age = _inventoryClock().difference(inventory!.fetchedAt);
    return age >= Duration.zero && age < _inventoryFreshFor;
  }

  void _scheduleInventoryExpiry() {
    _inventoryExpiryTimer?.cancel();
    if (!_foreground || !isInventoryFresh) return;
    final inventorySnapshot = inventory!;
    final generation = _generation;
    final remaining = inventorySnapshot.fetchedAt
        .add(_inventoryFreshFor)
        .difference(_inventoryClock());
    // Manual refresh still needs a redraw at expiry, but never a network read.
    _inventoryExpiryTimer = Timer(remaining, () {
      if (_disposed ||
          !_foreground ||
          generation != _generation ||
          !identical(inventorySnapshot, inventory)) {
        return;
      }
      if (isInventoryFresh) {
        _scheduleInventoryExpiry();
      } else {
        _retireForegroundEvidenceWindow();
        _notify();
      }
    });
  }

  bool get isInventoryWriteSafe =>
      isInventoryFresh && inventory!.malformedGuestRecords == 0;

  Future<void> _verifyGuestStatusBeforeMutation(
    PveGateway gateway,
    Guest guest,
    bool Function() stillCurrent,
  ) async {
    final status = await gateway.guestStatus(guest);
    if (!stillCurrent()) {
      throw const PveFailure(
        'Connection or inventory changed during live status verification.',
      );
    }
    if (status != guest.status) {
      throw const PveFailure(
        'Guest state changed during live status verification. Refresh and review again.',
      );
    }
  }

  GuestCreateReviewScope? guestCreateReviewScope({
    required String profileId,
    required int generation,
    required GuestCreateRequest request,
  }) {
    final session = _foregroundReadSession;
    final snapshot = inventory;
    final gateway = _gateway;
    final supported = switch (request) {
      QemuCreateRequest() => gateway is GuestCreateGateway,
      LxcCreateRequest() => gateway is LxcCreateReviewGateway,
    };
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        snapshot == null ||
        refreshing ||
        !isInventoryWriteSafe ||
        request.validationError != null ||
        !supported) {
      return null;
    }
    return (session: session, inventory: snapshot, request: request);
  }

  static bool _completeProvisioningPermissions(
    GuestPermissionSnapshot permissions,
  ) =>
      permissions.exactPathReported &&
      !permissions.truncated &&
      permissions.malformedPrivileges == 0;

  static List<String> _missingCreatePrivileges(
    GuestPermissionSnapshot permissions, {
    required bool lxc,
  }) => [
    for (final name in [
      'VM.Allocate',
      'VM.Config.CPU',
      'VM.Config.Memory',
      if (lxc) 'VM.Config.Network',
      'VM.Config.Options',
    ])
      if (!permissions.has(name)) name,
  ];

  /// Read-only evidence for an exact create draft. No VMID reservation,
  /// task, or mutation is made; the guarded submit path rechecks independently.
  Future<GuestCreateReadiness?> inspectGuestCreateReadiness(
    GuestCreateReviewScope scope, {
    bool Function()? isOpen,
  }) async {
    final gateway = _gateway;
    final session = scope.session.connection;
    final draft = scope.request.normalized();
    bool current() =>
        identical(gateway, _gateway) &&
        guestCreateReviewScope(
              profileId: session.profileId,
              generation: session.generation,
              request: scope.request,
            ) ==
            scope;
    bool open() => current() && (isOpen?.call() ?? true);
    GuestCreateReadiness? localBlocker() {
      final matches = scope.inventory.nodes
          .where((node) => node.name.trim() == draft.node)
          .take(2);
      if (!Node.isExactTargetName(draft.node) ||
          matches.length != 1 ||
          matches.single.name != draft.node ||
          matches.single.status != 'online') {
        return const GuestCreateReadiness.blocked(
          'The destination node is not uniquely online.',
        );
      }
      if (scope.inventory.guests.any((guest) => guest.vmid == draft.vmid)) {
        return const GuestCreateReadiness.blocked(
          'This VMID is already present in the current inventory.',
        );
      }
      if (isProvisioningTargetBlocked(draft.kind, draft.node, draft.vmid)) {
        return const GuestCreateReadiness.blocked(
          'This VMID has a pending or uncertain task. Check Tasks.',
        );
      }
      return null;
    }

    if (!open()) return null;
    final blocked = localBlocker();
    if (blocked != null) return blocked;
    bool reviewing() => open() && localBlocker() == null;
    final qemu = draft is QemuCreateRequest
        ? gateway as GuestCreateGateway
        : null;
    final lxc = draft is LxcCreateRequest
        ? gateway as LxcCreateReviewGateway
        : null;
    var issue = 'Could not verify the destination permissions.';
    try {
      final permissions =
          await (qemu?.permissionsForVmid(draft.vmid) ??
              lxc!.permissionsForVmid(draft.vmid));
      if (!reviewing()) return null;
      if (!_completeProvisioningPermissions(permissions)) {
        return GuestCreateReadiness.blocked(issue);
      }
      final missing = _missingCreatePrivileges(permissions, lxc: lxc != null);
      if (missing.isNotEmpty) {
        return GuestCreateReadiness.blocked(
          'Missing destination permissions: ${missing.join(', ')}.',
        );
      }
      if (draft is LxcCreateRequest && lxc != null) {
        issue =
            'Could not verify the selected container template and root filesystem storage.';
        final options = await lxc.lxcCreateSelection(
          draft,
          stillCurrent: reviewing,
        );
        if (!reviewing()) return null;
        if (options.incomplete || !options.supports(draft)) {
          return GuestCreateReadiness.blocked(issue);
        }

        issue =
            'Could not verify Datastore.AllocateSpace on root filesystem storage.';
        final rootfs = await lxc.permissionsForPath(
          '/storage/${draft.rootfsStorage}',
        );
        if (!reviewing()) return null;
        if (!_completeProvisioningPermissions(rootfs) ||
            !rootfs.has('Datastore.AllocateSpace')) {
          return GuestCreateReadiness.blocked(issue);
        }
        if (draft.templateStorage != draft.rootfsStorage) {
          issue =
              'Could not verify read permissions on the selected template storage.';
          final template = await lxc.permissionsForPath(
            '/storage/${draft.templateStorage}',
          );
          if (!reviewing()) return null;
          if (!_completeProvisioningPermissions(template) ||
              (!template.has('Datastore.Audit') &&
                  !template.has('Datastore.AllocateSpace'))) {
            return GuestCreateReadiness.blocked(issue);
          }
        }
      }

      issue =
          'The server could not confirm this VMID is available. Check it or choose another.';
      await (qemu?.assertVmidAvailable(draft.vmid) ??
          lxc!.assertVmidAvailable(draft.vmid));
      return reviewing() ? const GuestCreateReadiness.passed() : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(session.generation, error.message);
        return null;
      }
      return reviewing() ? GuestCreateReadiness.blocked(issue) : null;
    }
  }

  Future<void> runQemuCreate(
    QemuCreateRequest request, {
    required String profileId,
    required int generation,
  }) async {
    final gateway = _gateway;
    final GuestCreateGateway? createGateway = gateway is GuestCreateGateway
        ? gateway as GuestCreateGateway
        : null;
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) {
      throw PveFailure(validationError);
    }
    if (_disposed || active?.id != profileId || generation != _generation) {
      throw const PveFailure(
        'Connection changed; return to Guests before creating a VM.',
      );
    }
    if (!_foreground ||
        gateway == null ||
        createGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw const PveFailure(
        'Refresh a clean live inventory before creating a VM.',
      );
    }

    final snapshot = inventory!;
    final nodes = snapshot.nodes
        .where((node) => node.name == normalized.node)
        .toList();
    if (nodes.length != 1 || nodes.single.status != 'online') {
      throw const PveFailure(
        'Destination node is no longer confirmed online. Refresh and review again.',
      );
    }
    if (snapshot.guests.any((guest) => guest.vmid == normalized.vmid)) {
      throw const PveFailure(
        'Destination VMID is already present in the current inventory.',
      );
    }

    final key = _provisioningKey('qemu', normalized.node, normalized.vmid);
    final destinationKey = _provisioningVmidKey(normalized.vmid);
    final keys = {key, destinationKey};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier create has an unknown outcome. Verify server task history '
        'and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'A create operation is already pending for this VMID. Check Tasks.',
      );
    }

    _pendingGuestOperations.addAll(keys);
    _notify();
    var postAttempted = false;
    try {
      final live = await gateway.inventory();
      if (generation != _generation ||
          active?.id != profileId ||
          _disposed ||
          !_foreground ||
          deviceNetworkState == DeviceNetworkState.unavailable) {
        throw const PveFailure('Connection changed; VM create canceled.');
      }
      if (!identical(snapshot, inventory) ||
          refreshing ||
          !isInventoryWriteSafe) {
        throw const PveFailure(
          'Inventory changed during create verification. Refresh and review again.',
        );
      }
      if (live.malformedGuestRecords != 0) {
        throw const PveFailure(
          'Live inventory verification is incomplete. VM create was not submitted.',
        );
      }
      final liveNodes = live.nodes
          .where((node) => node.name == normalized.node)
          .toList();
      if (liveNodes.length != 1 || liveNodes.single.status != 'online') {
        throw const PveFailure(
          'Destination node is no longer online. VM create was not submitted.',
        );
      }
      if (live.guests.any((guest) => guest.vmid == normalized.vmid)) {
        throw const PveFailure(
          'Destination VMID became occupied. Choose another VMID.',
        );
      }

      final permissions = await createGateway.permissionsForVmid(
        normalized.vmid,
      );
      if (generation != _generation ||
          active?.id != profileId ||
          _disposed ||
          !_foreground ||
          deviceNetworkState == DeviceNetworkState.unavailable ||
          !identical(snapshot, inventory) ||
          refreshing ||
          !isInventoryWriteSafe) {
        throw const PveFailure(
          'Connection or inventory changed during create verification.',
        );
      }
      if (!_completeProvisioningPermissions(permissions)) {
        throw const PveFailure(
          'Could not verify the destination permissions.',
          status: 403,
        );
      }
      final missing = _missingCreatePrivileges(permissions, lxc: false);
      if (missing.isNotEmpty) {
        throw PveFailure(
          'The active token does not report required destination privileges: '
          '${missing.join(', ')}.',
          status: 403,
        );
      }

      await createGateway.assertVmidAvailable(normalized.vmid);
      if (generation != _generation ||
          active?.id != profileId ||
          _disposed ||
          !_foreground ||
          deviceNetworkState == DeviceNetworkState.unavailable ||
          !identical(snapshot, inventory) ||
          refreshing ||
          !isInventoryWriteSafe) {
        throw const PveFailure(
          'Connection or inventory changed during create verification.',
        );
      }

      postAttempted = true;
      final upid = await createGateway.createQemu(normalized);
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after create submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }
      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: normalized.node,
          title:
              'Create QEMU ${normalized.name} (${normalized.vmid}) on ${normalized.node}',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : postAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  Future<void> runLxcCreate(
    LxcCreateRequest request, {
    required String profileId,
    required int generation,
  }) async {
    final gateway = _gateway;
    final LxcCreateGateway? createGateway = gateway is LxcCreateGateway
        ? gateway as LxcCreateGateway
        : null;
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) {
      throw PveFailure(validationError);
    }
    if (_disposed || active?.id != profileId || generation != _generation) {
      throw const PveFailure(
        'Connection changed; return to Guests before creating a container.',
      );
    }
    if (!_foreground ||
        gateway == null ||
        createGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw const PveFailure(
        'Refresh a clean live inventory before creating a container.',
      );
    }

    final snapshot = inventory!;
    final nodes = snapshot.nodes
        .where((node) => node.name == normalized.node)
        .toList();
    if (nodes.length != 1 || nodes.single.status != 'online') {
      throw const PveFailure(
        'Destination node is no longer confirmed online. Refresh and review again.',
      );
    }
    if (snapshot.guests.any((guest) => guest.vmid == normalized.vmid)) {
      throw const PveFailure(
        'Destination VMID is already present in the current inventory.',
      );
    }

    final key = _provisioningKey('lxc', normalized.node, normalized.vmid);
    final destinationKey = _provisioningVmidKey(normalized.vmid);
    final keys = {key, destinationKey};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier create has an unknown outcome. Verify server task history '
        'and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'A create operation is already pending for this VMID. Check Tasks.',
      );
    }

    bool stillCurrent() =>
        generation == _generation &&
        active?.id == profileId &&
        !_disposed &&
        _foreground &&
        deviceNetworkState != DeviceNetworkState.unavailable &&
        identical(snapshot, inventory) &&
        !refreshing &&
        isInventoryWriteSafe;

    _pendingGuestOperations.addAll(keys);
    _notify();
    var postAttempted = false;
    try {
      final live = await gateway.inventory();
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection changed; container create canceled.',
        );
      }
      if (live.malformedGuestRecords != 0) {
        throw const PveFailure(
          'Live inventory verification is incomplete. Container create was not submitted.',
        );
      }
      final liveNodes = live.nodes
          .where((node) => node.name == normalized.node)
          .toList();
      if (liveNodes.length != 1 || liveNodes.single.status != 'online') {
        throw const PveFailure(
          'Destination node is no longer online. Container create was not submitted.',
        );
      }
      if (live.guests.any((guest) => guest.vmid == normalized.vmid)) {
        throw const PveFailure(
          'Destination VMID became occupied. Choose another VMID.',
        );
      }

      final options = await createGateway.lxcCreateOptions(normalized.node);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during container verification.',
        );
      }
      if (options.incomplete || !options.supports(normalized)) {
        throw const PveFailure(
          'Container template or root filesystem storage could not be cleanly revalidated. Refresh and review again.',
        );
      }

      final destinationPermissions = await createGateway.permissionsForVmid(
        normalized.vmid,
      );
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during container verification.',
        );
      }
      if (!_completeProvisioningPermissions(destinationPermissions)) {
        throw const PveFailure(
          'Could not verify the destination permissions.',
          status: 403,
        );
      }
      final missing = _missingCreatePrivileges(
        destinationPermissions,
        lxc: true,
      );
      if (missing.isNotEmpty) {
        throw PveFailure(
          'The active token does not report required destination privileges: '
          '${missing.join(', ')}.',
          status: 403,
        );
      }

      final rootfsPermissions = await createGateway.permissionsForPath(
        '/storage/${normalized.rootfsStorage}',
      );
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during container verification.',
        );
      }
      if (!_completeProvisioningPermissions(rootfsPermissions) ||
          !rootfsPermissions.has('Datastore.AllocateSpace')) {
        throw const PveFailure(
          'The active token does not report Datastore.AllocateSpace on the root filesystem storage.',
          status: 403,
        );
      }

      final templatePermissions = await createGateway.permissionsForPath(
        '/storage/${normalized.templateStorage}',
      );
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during container verification.',
        );
      }
      if (!_completeProvisioningPermissions(templatePermissions) ||
          (!templatePermissions.has('Datastore.Audit') &&
              !templatePermissions.has('Datastore.AllocateSpace'))) {
        throw const PveFailure(
          'The active token cannot read the selected container template storage.',
          status: 403,
        );
      }

      await createGateway.assertVmidAvailable(normalized.vmid);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during container verification.',
        );
      }

      postAttempted = true;
      final upid = await createGateway.createLxc(normalized);
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after container create submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }
      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: normalized.node,
          title:
              'Create LXC ${normalized.hostname} (${normalized.vmid}) on ${normalized.node}',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : postAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  static Guest? _matchingCloneTemplate(Inventory inventory, Guest source) {
    if (!source.isTemplate || (source.kind != 'qemu' && source.kind != 'lxc')) {
      return null;
    }
    final matches = inventory.guests
        .where((guest) => guest.vmid == source.vmid)
        .take(2);
    if (matches.length != 1) return null;
    final current = matches.single;
    return current.isTemplate &&
            current.kind == source.kind &&
            current.node == source.node &&
            current.name == source.name &&
            current.status == source.status
        ? current
        : null;
  }

  GuestCloneReviewScope? guestCloneReviewScope({
    required String profileId,
    required int generation,
    required Guest source,
    required GuestCloneRequest request,
  }) {
    final session = _foregroundReadSession;
    final snapshot = inventory;
    if (session == null ||
        session.connection.profileId != profileId ||
        session.connection.generation != generation ||
        snapshot == null ||
        refreshing ||
        !isInventoryWriteSafe ||
        _gateway is! GuestCloneGateway ||
        request.validationError != null ||
        !identical(_matchingCloneTemplate(snapshot, source), source)) {
      return null;
    }
    return (
      session: session,
      inventory: snapshot,
      source: source,
      request: request,
    );
  }

  /// Evidence for the selected same-node full clone. Queries do not reserve a
  /// source or VMID, submit a task, or establish datastore/network permission.
  Future<GuestCreateReadiness?> inspectGuestCloneReadiness(
    GuestCloneReviewScope scope, {
    bool Function()? isOpen,
  }) async {
    final gateway = _gateway;
    final session = scope.session.connection;
    final source = scope.source;
    final request = scope.request;
    bool current() =>
        identical(gateway, _gateway) &&
        guestCloneReviewScope(
              profileId: session.profileId,
              generation: session.generation,
              source: source,
              request: request,
            ) ==
            scope;
    bool open() => current() && (isOpen?.call() ?? true);
    if (gateway is! GuestCloneGateway || !open()) return null;
    if (!_isExactOnlineNode(scope.inventory, source.node)) {
      return const GuestCreateReadiness.blocked(
        'The template node is not uniquely online.',
      );
    }
    if (scope.inventory.guests.any((guest) => guest.vmid == request.newVmid)) {
      return const GuestCreateReadiness.blocked(
        'This destination VMID is already present in the current inventory.',
      );
    }
    bool blocked() =>
        isGuestActionBlocked(source) ||
        isProvisioningTargetBlocked(source.kind, source.node, request.newVmid);
    if (blocked()) {
      return const GuestCreateReadiness.blocked(
        'The template or destination VMID has a pending or uncertain task. Check Tasks.',
      );
    }

    bool reviewing() => open() && !blocked();
    final reader = gateway as GuestCloneGateway;
    var issue = 'Could not verify VM.Clone on the source template.';
    try {
      final sourcePermissions = await reader.permissionsForVmid(source.vmid);
      if (!reviewing()) return null;
      if (!_completeProvisioningPermissions(sourcePermissions) ||
          !sourcePermissions.has('VM.Clone')) {
        return GuestCreateReadiness.blocked(issue);
      }
      issue = 'Could not verify VM.Allocate for the destination VMID.';
      final targetPermissions = await reader.permissionsForVmid(
        request.newVmid,
      );
      if (!reviewing()) return null;
      if (!_completeProvisioningPermissions(targetPermissions) ||
          !targetPermissions.has('VM.Allocate')) {
        return GuestCreateReadiness.blocked(issue);
      }

      issue =
          'The server could not confirm this VMID is available. Check it or choose another.';
      await reader.assertVmidAvailable(request.newVmid);
      return reviewing() ? const GuestCreateReadiness.passed() : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(session.generation, error.message);
        return null;
      }
      return reviewing() ? GuestCreateReadiness.blocked(issue) : null;
    }
  }

  Future<void> runTemplateClone(
    Guest source,
    GuestCloneRequest request, {
    required String profileId,
    bool Function()? isOpen,
  }) async {
    final gateway = _gateway;
    final GuestCloneGateway? cloneGateway = gateway is GuestCloneGateway
        ? gateway as GuestCloneGateway
        : null;
    final generation = _generation;
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) {
      throw PveFailure(validationError);
    }
    if (_disposed || active?.id != profileId) {
      throw const PveFailure(
        'Connection changed; return to the template before cloning.',
      );
    }
    final session = _foregroundReadSession;
    if (session == null ||
        gateway == null ||
        cloneGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw const PveFailure(
        'Refresh a clean live inventory before cloning a template.',
      );
    }

    final snapshot = inventory!;
    if (!identical(_matchingCloneTemplate(snapshot, source), source) ||
        !_isExactOnlineNode(snapshot, source.node)) {
      throw const PveFailure(
        'Template or node inventory changed. Refresh and review the source again.',
      );
    }
    if (snapshot.guests.any((item) => item.vmid == normalized.newVmid)) {
      throw const PveFailure(
        'Destination VMID is already present in the current inventory.',
      );
    }

    final key = _guestKey(source);
    final destinationKey = _provisioningVmidKey(normalized.newVmid);
    final keys = {key, destinationKey};
    final blockedKeys = {...keys, _provisioningVmidKey(source.vmid)};
    if (blockedKeys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier clone has an unknown outcome. Verify server task history '
        'and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (blockedKeys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'An operation is already pending for this template or destination VMID. Check Tasks.',
      );
    }

    void requireCurrent() {
      if (generation != _generation ||
          active?.id != profileId ||
          _disposed ||
          session != _foregroundReadSession ||
          !identical(gateway, _gateway) ||
          !identical(snapshot, inventory) ||
          refreshing ||
          !isInventoryWriteSafe ||
          !(isOpen?.call() ?? true)) {
        throw const PveFailure(
          'Connection, inventory, or clone review changed during verification.',
        );
      }
    }

    _pendingGuestOperations.addAll(keys);
    _notify();
    var postAttempted = false;
    try {
      requireCurrent();
      final live = await gateway.inventory();
      requireCurrent();
      if (live.malformedGuestRecords != 0) {
        throw const PveFailure(
          'Live inventory verification is incomplete. Clone was not submitted.',
        );
      }
      if (_matchingCloneTemplate(live, source) == null ||
          !_isExactOnlineNode(live, source.node)) {
        throw const PveFailure(
          'The template or node changed. Refresh and review the source again.',
        );
      }
      if (live.guests.any((item) => item.vmid == normalized.newVmid)) {
        throw const PveFailure(
          'Destination VMID became occupied. Choose another VMID.',
        );
      }

      final sourcePermissions = await cloneGateway.permissionsForVmid(
        source.vmid,
      );
      requireCurrent();
      if (!_completeProvisioningPermissions(sourcePermissions) ||
          !sourcePermissions.has('VM.Clone')) {
        throw const PveFailure(
          'The active token does not report VM.Clone on this template.',
          status: 403,
        );
      }
      final destinationPermissions = await cloneGateway.permissionsForVmid(
        normalized.newVmid,
      );
      requireCurrent();
      if (!_completeProvisioningPermissions(destinationPermissions) ||
          !destinationPermissions.has('VM.Allocate')) {
        throw const PveFailure(
          'The active token does not report VM.Allocate for the destination VMID.',
          status: 403,
        );
      }

      // This is a last-moment server-side collision check. A successful GET is
      // still followed by exactly one clone POST; the POST remains authoritative.
      await cloneGateway.assertVmidAvailable(normalized.newVmid);
      requireCurrent();

      postAttempted = true;
      final upid = await cloneGateway.cloneTemplate(source, normalized);
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after clone submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }
      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: source.node,
          title:
              'Clone ${source.name} (${source.vmid}) → ${normalized.name} (${normalized.newVmid})',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          session == _foregroundReadSession &&
          identical(gateway, _gateway) &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : postAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  static bool _onlineMigrationNode(Inventory inventory, String name) {
    final matches = inventory.nodes.where((node) => node.name == name).take(2);
    return matches.length == 1 && matches.single.status == 'online';
  }

  static void _verifyMigrationPermission(GuestPermissionSnapshot permissions) {
    if (!permissions.exactPathReported ||
        permissions.truncated ||
        permissions.malformedPrivileges != 0 ||
        !permissions.has('VM.Migrate')) {
      throw const PveFailure(
        'Could not verify VM.Migrate on this guest.',
        status: 403,
      );
    }
  }

  GuestMigrationScope? guestMigrationScope({
    required String profileId,
    required int generation,
    required Guest guest,
    required String targetNode,
  }) {
    final source = _guestConfigObservation(
      profileId: profileId,
      generation: generation,
      guest: guest,
      supported:
          _gateway is GuestMigrationGateway &&
          GuestMigrationPreflight.versionBlocker(
                guest.kind,
                active?.lastServerVersion,
              ) ==
              null,
      eligible: _guestConfigReadTarget,
    );
    if (source == null ||
        !identical(source.guest, guest) ||
        guest.isTemplate ||
        (!guest.isRunning && !guest.isStopped) ||
        isGuestActionBlocked(guest) ||
        targetNode == guest.node ||
        targetNode.trim() != targetNode ||
        !GuestMigrationRequest(targetNode: targetNode).isValid) {
      return null;
    }
    return _onlineMigrationNode(source.observation, guest.node) &&
            _onlineMigrationNode(source.observation, targetNode)
        ? (source: source, targetNode: targetNode)
        : null;
  }

  /// An ephemeral, GET-only preview. It never reserves a guest or authorizes
  /// a write; runGuestMigration performs independent checks after approval.
  Future<GuestMigrationPreflight?> inspectGuestMigration(
    GuestMigrationScope scope, {
    bool Function()? isOpen,
  }) async {
    final gateway = _gateway;
    final session = scope.source.session;
    final guest = scope.source.guest;
    bool current() =>
        identical(gateway, _gateway) &&
        guestMigrationScope(
              profileId: session.profileId,
              generation: session.generation,
              guest: guest,
              targetNode: scope.targetNode,
            ) ==
            scope;
    bool reviewing() => current() && (isOpen?.call() ?? true);
    if (gateway is! GuestMigrationGateway || !reviewing()) return null;
    final reader = gateway as GuestMigrationGateway;
    try {
      final permissions = await reader.guestPermissions(guest);
      if (!reviewing()) return null;
      _verifyMigrationPermission(permissions);
      final result = await reader.migrationPreflight(guest, scope.targetNode);
      return reviewing() ? result : null;
    } on PveFailure catch (error) {
      if (!current()) return null;
      if (error.status == 401) {
        await _recordAuthenticatedReadLoss(session.generation, error.message);
        return null;
      }
      if (!reviewing()) return null;
      rethrow;
    }
  }

  Future<void> runGuestMigration(
    Guest source,
    GuestMigrationRequest request, {
    required String profileId,
    required int generation,
  }) async {
    final gateway = _gateway;
    final GuestMigrationGateway? migrationGateway =
        gateway is GuestMigrationGateway
        ? gateway as GuestMigrationGateway
        : null;
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) {
      throw PveFailure(validationError);
    }
    if (_disposed || generation != _generation || active?.id != profileId) {
      throw const PveFailure(
        'Connection changed; return to the guest before migrating.',
      );
    }
    if (source.isTemplate) {
      throw const PveFailure(
        'Templates cannot be migrated. Clone the template instead.',
      );
    }
    final versionBlocker = GuestMigrationPreflight.versionBlocker(
      source.kind,
      active?.lastServerVersion,
    );
    if (versionBlocker != null) throw PveFailure(versionBlocker);
    if (!source.isRunning && !source.isStopped) {
      throw const PveFailure(
        'Guest state must be running or stopped before migration.',
      );
    }
    if (normalized.targetNode == source.node) {
      throw const PveFailure(
        'Choose a destination node different from the source node.',
      );
    }
    if (!_foreground ||
        gateway == null ||
        migrationGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw const PveFailure(
        'Refresh a clean live inventory before migrating a guest.',
      );
    }

    final snapshot = inventory!;
    final key = _guestKey(source);
    final vmidKey = _provisioningVmidKey(source.vmid);
    final keys = {key, vmidKey};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier operation for this guest has an unknown outcome. '
        'Verify server task history and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'An operation is already pending for this guest. Check Tasks.',
      );
    }

    // Check the same scope as the preview before taking the reservation.
    // Once reserved, calling guestMigrationScope again would block our own
    // operation, so compare its connection and inventory evidence directly.
    final review = guestMigrationScope(
      profileId: profileId,
      generation: generation,
      guest: source,
      targetNode: normalized.targetNode,
    );
    if (review == null) {
      throw const PveFailure(
        'The guest or migration nodes changed. Refresh and review again.',
      );
    }
    final session = (
      connection: review.source.session,
      foregroundEpoch: review.source.foregroundEpoch,
    );
    bool stillCurrent() =>
        identical(gateway, _gateway) &&
        session == _foregroundReadSession &&
        generation == _generation &&
        active?.id == profileId &&
        !_disposed &&
        _foreground &&
        deviceNetworkState != DeviceNetworkState.unavailable &&
        identical(snapshot, inventory) &&
        !refreshing &&
        isInventoryWriteSafe;

    _pendingGuestOperations.addAll(keys);
    _notify();
    var postAttempted = false;
    try {
      final live = await gateway.inventory();
      if (!stillCurrent()) {
        throw const PveFailure('Connection changed; migration canceled.');
      }
      if (live.malformedGuestRecords != 0) {
        throw const PveFailure(
          'Live inventory verification is incomplete. Migration was not submitted.',
        );
      }

      final liveSources = live.guests
          .where((item) => item.vmid == source.vmid)
          .take(2);
      if (liveSources.length != 1 ||
          liveSources.single.kind != source.kind ||
          liveSources.single.node != source.node ||
          liveSources.single.name != source.name ||
          liveSources.single.isTemplate ||
          !_onlineMigrationNode(live, source.node)) {
        throw const PveFailure(
          'The source guest or node changed. Refresh and review again.',
        );
      }
      final liveSource = liveSources.single;
      if (liveSource.status != source.status) {
        throw const PveFailure(
          'Guest state changed during migration verification. Refresh and review again.',
        );
      }

      if (!_onlineMigrationNode(live, normalized.targetNode)) {
        throw const PveFailure(
          'Destination node is no longer online. Migration was not submitted.',
        );
      }

      final permissions = await migrationGateway.guestPermissions(liveSource);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during migration verification.',
        );
      }
      _verifyMigrationPermission(permissions);

      final preflight = await migrationGateway.migrationPreflight(
        liveSource,
        normalized.targetNode,
      );
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during migration verification.',
        );
      }
      final blocker = preflight.blocker(liveSource, normalized.targetNode);
      if (blocker != null) throw PveFailure(blocker);

      await _verifyGuestStatusBeforeMutation(gateway, liveSource, stillCurrent);
      postAttempted = true;
      final upid = await migrationGateway.migrateGuest(liveSource, normalized);
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after migration submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }
      if (isHaMigrationWorker(liveSource.node, upid)) {
        _haMigrationDestinations[upid] = (
          vmid: liveSource.vmid,
          kind: liveSource.kind,
          name: liveSource.name,
          node: normalized.targetNode,
        );
      }
      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: source.node,
          title:
              'Migrate ${source.name} (${source.vmid}) '
              '${source.node} → ${normalized.targetNode}',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : postAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
        _pendingGuestOperations.remove(vmidKey);
      }
      if (generation == _generation) _notify();
    }
  }

  Future<void> runGuestSnapshotCreate(
    Guest source,
    GuestSnapshotCreateRequest request, {
    required String profileId,
    required int generation,
    bool Function()? isOpen,
  }) async {
    final gateway = _gateway;
    final GuestSnapshotCreateGateway? snapshotGateway =
        gateway is GuestSnapshotCreateGateway
        ? gateway as GuestSnapshotCreateGateway
        : null;
    if (_disposed || generation != _generation || active?.id != profileId) {
      throw const PveFailure(
        'Connection changed; return to the guest before taking a snapshot.',
      );
    }
    if (source.isTemplate) {
      throw const PveFailure(
        'Template snapshots are not exposed by this guarded workflow.',
      );
    }
    if (!source.isRunning && !source.isStopped) {
      throw const PveFailure(
        'Refresh the guest before taking a snapshot; its state is unknown.',
      );
    }
    final normalized = request.normalized();
    final validationError = normalized.validationErrorFor(source.kind);
    if (validationError != null) throw PveFailure(validationError);
    final session = _foregroundReadSession;
    if (session == null ||
        gateway == null ||
        snapshotGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw const PveFailure(
        'Refresh a clean live inventory before taking a snapshot.',
      );
    }

    final inventorySnapshot = inventory!;
    final sourceMatches = inventorySnapshot.guests
        .where(
          (item) =>
              item.kind == source.kind &&
              item.vmid == source.vmid &&
              item.node == source.node,
        )
        .toList();
    if (sourceMatches.length != 1 ||
        !identical(sourceMatches.single, source) ||
        sourceMatches.single.status != source.status ||
        sourceMatches.single.isTemplate) {
      throw const PveFailure(
        'Guest inventory changed. Refresh and review the snapshot target again.',
      );
    }

    if (!_isExactOnlineNode(inventorySnapshot, source.node)) {
      throw const PveFailure(
        'The guest node is not uniquely online. Refresh and review again.',
      );
    }

    final key = _guestKey(source);
    final vmidKey = _provisioningVmidKey(source.vmid);
    final keys = {key, vmidKey};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier operation for this guest has an unknown outcome. '
        'Verify server task history and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'An operation is already pending for this guest. Check Tasks.',
      );
    }

    bool stillCurrent() =>
        identical(gateway, _gateway) &&
        session == _foregroundReadSession &&
        generation == _generation &&
        active?.id == profileId &&
        !_disposed &&
        _foreground &&
        deviceNetworkState != DeviceNetworkState.unavailable &&
        identical(inventorySnapshot, inventory) &&
        !refreshing &&
        isInventoryWriteSafe &&
        (isOpen?.call() ?? true);

    _pendingGuestOperations.addAll(keys);
    _notify();
    var postAttempted = false;
    try {
      // Reserving the guest notifies synchronous listeners. Recheck scope
      // before starting I/O, not just when the read returns.
      if (!stillCurrent()) {
        throw const PveFailure('Review changed; snapshot canceled.');
      }
      final live = await gateway.inventory();
      if (!stillCurrent()) {
        throw const PveFailure('Connection changed; snapshot canceled.');
      }
      if (live.malformedGuestRecords != 0) {
        throw const PveFailure(
          'Live inventory verification is incomplete. Snapshot was not submitted.',
        );
      }

      final liveSources = live.guests
          .where((item) => item.vmid == source.vmid)
          .take(2);
      if (liveSources.length != 1 ||
          liveSources.single.kind != source.kind ||
          liveSources.single.node != source.node ||
          liveSources.single.name != source.name ||
          liveSources.single.isTemplate) {
        throw const PveFailure(
          'The guest identity changed during verification. Refresh and review again.',
        );
      }
      final liveSource = liveSources.single;
      if (!_isExactOnlineNode(live, liveSource.node)) {
        throw const PveFailure(
          'The guest node is no longer uniquely online. Snapshot was not submitted.',
        );
      }
      if (liveSource.status != source.status ||
          (!liveSource.isRunning && !liveSource.isStopped)) {
        throw const PveFailure(
          'Guest state changed during snapshot verification. Refresh and review it again.',
        );
      }

      final permissions = await snapshotGateway.guestPermissions(liveSource);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during snapshot verification.',
        );
      }
      if (!_canVerifySnapshotPrivilege(permissions)) {
        throw const PveFailure(
          'Could not verify VM.Snapshot on this guest.',
          status: 403,
        );
      }

      final currentSnapshots = await snapshotGateway.guestSnapshots(liveSource);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during snapshot-name verification.',
        );
      }
      final readiness = GuestSnapshotCreateReadiness.fromInventory(
        currentSnapshots,
      );
      final blocker =
          readiness.blocker ?? readiness.nameConflict(normalized.name);
      if (blocker != null) throw PveFailure(blocker);

      await _verifyGuestStatusBeforeMutation(gateway, liveSource, stillCurrent);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during snapshot verification.',
        );
      }
      postAttempted = true;
      final upid = await snapshotGateway.createGuestSnapshot(
        liveSource,
        normalized,
      );
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after snapshot submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }

      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: source.node,
          title:
              'Snapshot ${source.name} (${source.vmid}) • ${normalized.name}',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : postAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  Future<void> runGuestSnapshotDelete(
    Guest source,
    GuestSnapshot snapshot, {
    required String profileId,
    required int generation,
  }) => _runGuestSnapshotLifecycle(
    source,
    snapshot,
    profileId: profileId,
    generation: generation,
    action: _GuestSnapshotLifecycleAction.delete,
  );

  Future<void> runGuestSnapshotRollback(
    Guest source,
    GuestSnapshot snapshot, {
    required String profileId,
    required int generation,
  }) => _runGuestSnapshotLifecycle(
    source,
    snapshot,
    profileId: profileId,
    generation: generation,
    action: _GuestSnapshotLifecycleAction.rollback,
  );

  Future<void> _runGuestSnapshotLifecycle(
    Guest source,
    GuestSnapshot snapshot, {
    required String profileId,
    required int generation,
    required _GuestSnapshotLifecycleAction action,
  }) async {
    final gateway = _gateway;
    final GuestSnapshotMutationGateway? mutationGateway =
        gateway is GuestSnapshotMutationGateway
        ? gateway as GuestSnapshotMutationGateway
        : null;
    final rollback = action == _GuestSnapshotLifecycleAction.rollback;
    final actionVerb = rollback ? 'rolling back' : 'deleting';
    final actionLabel = rollback ? 'rollback' : 'delete';

    if (_disposed || generation != _generation || active?.id != profileId) {
      throw PveFailure(
        'Connection changed; return to the guest before $actionVerb a snapshot.',
      );
    }
    if (source.isTemplate) {
      throw const PveFailure(
        'Template snapshots are not exposed by this guarded workflow.',
      );
    }
    if (rollback && !source.isStopped) {
      throw const PveFailure(
        'Stop the guest and refresh before rolling back a snapshot.',
      );
    }
    if (!rollback && !source.isRunning && !source.isStopped) {
      throw const PveFailure(
        'Refresh the guest before deleting a snapshot; its state is unknown.',
      );
    }
    final validationError = snapshot.mutationValidationError;
    if (validationError != null) throw PveFailure(validationError);
    if (rollback && snapshot.includesMemory == true) {
      throw const PveFailure(
        'Snapshots that include QEMU RAM state require a separate '
        'power-aware rollback workflow.',
      );
    }
    if (!_foreground ||
        gateway == null ||
        mutationGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw PveFailure(
        'Refresh a clean live inventory before $actionVerb this snapshot.',
      );
    }

    final inventorySnapshot = inventory!;
    final sourceMatches = inventorySnapshot.guests
        .where(
          (item) =>
              item.kind == source.kind &&
              item.vmid == source.vmid &&
              item.node == source.node,
        )
        .toList();
    if (sourceMatches.length != 1 ||
        !identical(sourceMatches.single, source) ||
        sourceMatches.single.status != source.status ||
        sourceMatches.single.isTemplate) {
      throw const PveFailure(
        'Guest inventory changed. Refresh and review the snapshot target again.',
      );
    }

    final key = _guestKey(source);
    final vmidKey = _provisioningVmidKey(source.vmid);
    final keys = {key, vmidKey};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier operation for this guest has an unknown outcome. '
        'Verify server task history and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'An operation is already pending for this guest. Check Tasks.',
      );
    }

    bool stillCurrent() =>
        generation == _generation &&
        active?.id == profileId &&
        !_disposed &&
        _foreground &&
        deviceNetworkState != DeviceNetworkState.unavailable &&
        identical(inventorySnapshot, inventory) &&
        !refreshing &&
        isInventoryWriteSafe;

    _pendingGuestOperations.addAll(keys);
    _notify();
    var mutationAttempted = false;
    try {
      final live = await gateway.inventory();
      if (!stillCurrent()) {
        throw PveFailure('Connection changed; snapshot $actionLabel canceled.');
      }
      if (live.malformedGuestRecords != 0) {
        throw PveFailure(
          'Live inventory verification is incomplete. Snapshot $actionLabel was not submitted.',
        );
      }

      final liveSources = live.guests
          .where(
            (item) =>
                item.kind == source.kind &&
                item.vmid == source.vmid &&
                item.node == source.node,
          )
          .toList();
      if (liveSources.length != 1 ||
          liveSources.single.isTemplate ||
          liveSources.single.status != source.status ||
          liveSources.single.name != source.name) {
        throw PveFailure(
          'The guest moved, disappeared, was renamed, or changed state during '
          'verification. Snapshot $actionLabel was not submitted.',
        );
      }
      final liveSource = liveSources.single;
      if (rollback && !liveSource.isStopped) {
        throw const PveFailure(
          'The guest is no longer stopped. Snapshot rollback was not submitted.',
        );
      }

      final permissions = await mutationGateway.guestPermissions(liveSource);
      if (!stillCurrent()) {
        throw PveFailure(
          'Connection or inventory changed during snapshot $actionLabel verification.',
        );
      }
      final hasPermission = rollback
          ? permissions.has('VM.Snapshot') ||
                permissions.has('VM.Snapshot.Rollback')
          : permissions.has('VM.Snapshot');
      if (!hasPermission) {
        throw PveFailure(
          rollback
              ? 'The active token does not report VM.Snapshot or '
                    'VM.Snapshot.Rollback on this guest.'
              : 'The active token does not report VM.Snapshot on this guest.',
          status: 403,
        );
      }

      final currentSnapshots = await mutationGateway.guestSnapshots(liveSource);
      if (!stillCurrent()) {
        throw PveFailure(
          'Connection or inventory changed during snapshot $actionLabel verification.',
        );
      }
      if (!currentSnapshots.isComplete) {
        throw PveFailure(
          'Snapshot inventory verification is incomplete. '
          'Snapshot $actionLabel was not submitted.',
        );
      }
      final freshMatches = currentSnapshots.snapshots
          .where((item) => !item.isCurrent && item.name == snapshot.name)
          .toList();
      if (freshMatches.length != 1) {
        throw PveFailure(
          'Snapshot "${snapshot.name}" no longer exists. Refresh before retrying.',
        );
      }
      final freshSnapshot = freshMatches.single;
      if (!freshSnapshot.sameMetadataAs(snapshot)) {
        throw PveFailure(
          'Snapshot "${snapshot.name}" changed during verification. '
          'Refresh and review it again.',
        );
      }
      if (rollback && freshSnapshot.includesMemory == true) {
        throw const PveFailure(
          'The snapshot now reports QEMU RAM state and cannot use this '
          'stopped-only workflow.',
        );
      }

      await _verifyGuestStatusBeforeMutation(gateway, liveSource, stillCurrent);
      mutationAttempted = true;
      final upid = rollback
          ? await mutationGateway.rollbackGuestSnapshot(
              liveSource,
              freshSnapshot,
            )
          : await mutationGateway.deleteGuestSnapshot(
              liveSource,
              freshSnapshot,
            );
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw PveFailure(
          'Connection changed after snapshot $actionLabel submission. '
          'Check server task history.',
          mayHaveExecuted: true,
        );
      }

      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: source.node,
          title: rollback
              ? 'Rollback ${source.name} (${source.vmid}) • ${snapshot.name}'
              : 'Delete snapshot ${source.name} (${source.vmid}) • ${snapshot.name}',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : mutationAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  Future<void> runGuestBackup(
    Guest source,
    GuestBackupRequest request, {
    required String profileId,
    required int generation,
  }) async {
    final gateway = _gateway;
    final GuestBackupGateway? backupGateway = gateway is GuestBackupGateway
        ? gateway as GuestBackupGateway
        : null;
    if (_disposed || generation != _generation || active?.id != profileId) {
      throw const PveFailure(
        'Connection changed; return to the guest before starting a backup.',
      );
    }
    if (source.isTemplate) {
      throw const PveFailure(
        'Template backup is not exposed by this guarded guest workflow.',
      );
    }
    if (!source.isRunning && !source.isStopped) {
      throw const PveFailure(
        'Refresh the guest before starting a backup; its state is unknown.',
      );
    }
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) throw PveFailure(validationError);
    if (!_foreground ||
        gateway == null ||
        backupGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw const PveFailure(
        'Refresh a clean live inventory before starting a backup.',
      );
    }

    final inventorySnapshot = inventory!;
    final sourceMatches = inventorySnapshot.guests
        .where(
          (item) =>
              item.kind == source.kind &&
              item.vmid == source.vmid &&
              item.node == source.node,
        )
        .toList();
    if (sourceMatches.length != 1 ||
        !identical(sourceMatches.single, source) ||
        sourceMatches.single.status != source.status ||
        sourceMatches.single.isTemplate) {
      throw const PveFailure(
        'Guest inventory changed. Refresh and review the backup target again.',
      );
    }

    final key = _guestKey(source);
    final vmidKey = _provisioningVmidKey(source.vmid);
    final keys = {key, vmidKey};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier operation for this guest has an unknown outcome. '
        'Verify server task history and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'An operation is already pending for this guest. Check Tasks.',
      );
    }

    bool stillCurrent() =>
        generation == _generation &&
        active?.id == profileId &&
        !_disposed &&
        _foreground &&
        deviceNetworkState != DeviceNetworkState.unavailable &&
        identical(inventorySnapshot, inventory) &&
        !refreshing &&
        isInventoryWriteSafe;

    _pendingGuestOperations.addAll(keys);
    _notify();
    var postAttempted = false;
    try {
      final live = await gateway.inventory();
      if (!stillCurrent()) {
        throw const PveFailure('Connection changed; backup canceled.');
      }
      if (live.malformedGuestRecords != 0) {
        throw const PveFailure(
          'Live inventory verification is incomplete. Backup was not submitted.',
        );
      }

      final liveSources = live.guests
          .where(
            (item) =>
                item.kind == source.kind &&
                item.vmid == source.vmid &&
                item.node == source.node,
          )
          .toList();
      if (liveSources.length != 1 || liveSources.single.isTemplate) {
        throw const PveFailure(
          'The guest moved, disappeared, or became a template during verification.',
        );
      }
      final liveSource = liveSources.single;
      if (liveSource.status != source.status ||
          (!liveSource.isRunning && !liveSource.isStopped)) {
        throw const PveFailure(
          'Guest state changed during backup verification. Refresh and review it again.',
        );
      }

      final permissions = await backupGateway.guestPermissions(liveSource);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during backup verification.',
        );
      }
      if (!permissions.has('VM.Backup')) {
        throw const PveFailure(
          'The active token does not report VM.Backup on this guest.',
          status: 403,
        );
      }

      final backupStorages = await backupGateway.backupStorages(
        liveSource.node,
      );
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during backup-storage verification.',
        );
      }
      if (!backupStorages.contains(normalized.storage)) {
        throw PveFailure(
          'Backup storage "${normalized.storage}" is not active and backup-capable on this node.',
        );
      }

      final storagePermissions = await backupGateway.permissionsForPath(
        '/storage/${normalized.storage}',
      );
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during storage permission verification.',
        );
      }
      if (!storagePermissions.has('Datastore.AllocateSpace')) {
        throw const PveFailure(
          'The active token does not report Datastore.AllocateSpace on the selected backup storage.',
          status: 403,
        );
      }

      await _verifyGuestStatusBeforeMutation(gateway, liveSource, stillCurrent);
      postAttempted = true;
      final upid = await backupGateway.startGuestBackup(liveSource, normalized);
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after backup submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }

      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: source.node,
          title:
              'Backup ${source.name} (${source.vmid}) • ${normalized.storage}',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : postAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  Future<void> runGuestDeletion(
    Guest source, {
    required String profileId,
    required int generation,
  }) async {
    final gateway = _gateway;
    final GuestDeleteGateway? deleteGateway = gateway is GuestDeleteGateway
        ? gateway as GuestDeleteGateway
        : null;
    if (_disposed || generation != _generation || active?.id != profileId) {
      throw const PveFailure(
        'Connection changed; return to the guest before deleting.',
      );
    }
    if (source.isTemplate) {
      throw const PveFailure(
        'Template deletion is not exposed by this guarded guest workflow.',
      );
    }
    if (!source.isStopped) {
      throw const PveFailure('Stop the guest before deleting it.');
    }
    if (!_foreground ||
        gateway == null ||
        deleteGateway == null ||
        !isInventoryWriteSafe ||
        refreshing ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      throw const PveFailure(
        'Refresh a clean live inventory before deleting a guest.',
      );
    }

    final snapshot = inventory!;
    final sourceMatches = snapshot.guests
        .where(
          (item) =>
              item.kind == source.kind &&
              item.vmid == source.vmid &&
              item.node == source.node,
        )
        .toList();
    if (sourceMatches.length != 1 ||
        !identical(sourceMatches.single, source) ||
        sourceMatches.single.status != source.status ||
        sourceMatches.single.isTemplate) {
      throw const PveFailure(
        'Guest inventory changed. Refresh and review the deletion target again.',
      );
    }

    final key = _guestKey(source);
    final vmidKey = _provisioningVmidKey(source.vmid);
    final keys = {key, vmidKey};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier operation for this guest has an unknown outcome. '
        'Verify server task history and inventory before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'An operation is already pending for this guest. Check Tasks.',
      );
    }

    bool stillCurrent() =>
        generation == _generation &&
        active?.id == profileId &&
        !_disposed &&
        _foreground &&
        deviceNetworkState != DeviceNetworkState.unavailable &&
        identical(snapshot, inventory) &&
        !refreshing &&
        isInventoryWriteSafe;

    _pendingGuestOperations.addAll(keys);
    _notify();
    var deleteAttempted = false;
    try {
      final live = await gateway.inventory();
      if (!stillCurrent()) {
        throw const PveFailure('Connection changed; deletion canceled.');
      }
      if (live.malformedGuestRecords != 0) {
        throw const PveFailure(
          'Live inventory verification is incomplete. Deletion was not submitted.',
        );
      }

      final liveSources = live.guests
          .where(
            (item) =>
                item.kind == source.kind &&
                item.vmid == source.vmid &&
                item.node == source.node,
          )
          .toList();
      if (liveSources.length != 1 || liveSources.single.isTemplate) {
        throw const PveFailure(
          'The guest moved, disappeared, or became a template during verification.',
        );
      }
      final liveSource = liveSources.single;
      if (!liveSource.isStopped || liveSource.status != source.status) {
        throw const PveFailure(
          'Guest state changed during deletion verification. It must remain stopped.',
        );
      }
      if (liveSource.name != source.name) {
        throw const PveFailure(
          'Guest name changed during deletion verification. Refresh and confirm the exact target again.',
        );
      }

      final permissions = await deleteGateway.guestPermissions(liveSource);
      if (!stillCurrent()) {
        throw const PveFailure(
          'Connection or inventory changed during deletion verification.',
        );
      }
      if (!permissions.has('VM.Allocate')) {
        throw const PveFailure(
          'The active token does not report VM.Allocate on this guest.',
          status: 403,
        );
      }

      await _verifyGuestStatusBeforeMutation(gateway, liveSource, stillCurrent);
      deleteAttempted = true;
      final upid = await deleteGateway.deleteGuest(liveSource);
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after deletion submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }
      _taskTargets[upid] = keys;
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: source.node,
          title: 'Delete ${source.name} (${source.vmid})',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : deleteAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  Future<void> runAction(
    Guest guest,
    GuestAction action, {
    required String profileId,
  }) async {
    final gateway = _gateway;
    final generation = _generation;
    if (_disposed || active?.id != profileId) {
      throw const PveFailure(
        'Connection changed; return to the guest list before acting.',
      );
    }
    if (!_foreground ||
        gateway == null ||
        !isInventoryWriteSafe ||
        refreshing) {
      throw const PveFailure(
        'Refresh a clean live inventory before making changes.',
      );
    }

    // A guest shown by an old screen must not authorize a command. A VMID
    // present at multiple nodes is ambiguous even if its status matches.
    final snapshot = inventory!;
    final matches = snapshot.guests
        .where((item) => item.kind == guest.kind && item.vmid == guest.vmid)
        .toList();
    if (matches.length != 1 ||
        !identical(matches.single, guest) ||
        matches.single.node != guest.node ||
        matches.single.status != guest.status) {
      throw const PveFailure(
        'Guest inventory changed. Refresh and review the target again.',
      );
    }
    if (guest.isTemplate) {
      throw const PveFailure(
        'Templates cannot use power actions. Use the guarded clone workflow for supported template cloning.',
      );
    }
    if (!action.allowedFor(guest)) {
      throw const PveFailure(
        'This action is not available for the current guest state.',
      );
    }

    final key = _guestKey(guest);
    final keys = {key, _provisioningVmidKey(guest.vmid)};
    if (keys.any(_uncertainGuestOperations.contains)) {
      throw const PveFailure(
        'An earlier action has an unknown outcome. Verify the guest and '
        'server task history before reconnecting and trying again.',
        mayHaveExecuted: true,
      );
    }
    if (keys.any(_pendingGuestOperations.contains)) {
      throw const PveFailure(
        'An operation is already pending for this guest. Check Tasks.',
      );
    }
    // Reserve the target synchronously before the first await. This prevents
    // double-taps or independent screens from submitting duplicate writes.
    _pendingGuestOperations.addAll(keys);
    _notify();
    var postAttempted = false;
    try {
      final actual = await gateway.guestStatus(guest);
      if (generation != _generation ||
          active?.id != profileId ||
          _disposed ||
          !_foreground) {
        throw const PveFailure('Connection changed; action canceled.');
      }
      if (!identical(snapshot, inventory) ||
          refreshing ||
          !isInventoryWriteSafe) {
        throw const PveFailure(
          'Inventory changed during verification. Refresh and review again.',
        );
      }
      if (actual != guest.status) {
        throw const PveFailure(
          'Guest state changed. Refresh and review before retrying.',
        );
      }

      // A receipt observed before this POST cannot identify a new submission.
      // Snapshot the already-loaded history; don't query or reject our own
      // new receipt just because another read completed while the POST waited.
      final knownReceipts = {
        for (final task in serverTasks)
          if (task.node == guest.node) task.upid,
      };
      // Exactly one POST; no automatic retry after an ambiguous failure.
      postAttempted = true;
      final upid = await gateway.submit(guest, action);
      if (generation != _generation || active?.id != profileId || _disposed) {
        throw const PveFailure(
          'Connection changed after submission. Check server task history.',
          mayHaveExecuted: true,
        );
      }
      if (knownReceipts.contains(upid) ||
          _taskTargets.containsKey(upid) ||
          tasks.any((task) => task.upid == upid)) {
        throw const PveFailure(
          'The server reused a power task identifier. The outcome is unknown; check Proxmox before retrying.',
          mayHaveExecuted: true,
        );
      }
      _taskTargets[upid] = keys;
      _powerActionTargets[upid] = (guest: guest, action: action);
      tasks.insert(
        0,
        TrackedTask(
          upid: upid,
          node: guest.node,
          title: '${action.label} ${guest.name} (${guest.vmid})',
          startedAt: DateTime.now(),
          outcome: OperationOutcome.running,
          requiresPowerReceipt: true,
        ),
      );
      _notify();
      if (_foreground) _startPolling();
    } catch (error) {
      if (generation == _generation &&
          error is PveFailure &&
          error.status == 401) {
        message = error.message;
        unawaited(_clearOfflineAfterAuth(generation));
      }
      // A failed POST can have executed on the server; do not allow another
      // local submission until the operator reviews the server-side result.
      if (generation == _generation &&
          (error is PveFailure ? error.mayHaveExecuted : postAttempted)) {
        _uncertainGuestOperations.addAll(keys);
      }
      rethrow;
    } finally {
      if (generation == _generation &&
          !_taskTargets.values.any((targets) => targets.contains(key))) {
        _pendingGuestOperations.removeAll(keys);
      }
      if (generation == _generation) _notify();
    }
  }

  /// Android's default-network signal is not a PVE server reachability test.
  void setDeviceNetworkState(DeviceNetworkState next) {
    if (_disposed || next == deviceNetworkState) return;
    deviceNetworkState = next;
    if (next == DeviceNetworkState.unavailable) {
      _retireBackupTaskWindow();
      _interruptThresholdSamples();
      _networkEpoch++;
      _requiresRecovery = true;
      if (_gatewayValidated || serverTasks.isNotEmpty) {
        serverTaskMessage = _staleTaskHistory;
      }
      _pollTimer?.cancel();
      _autoRefreshTimer?.cancel();
      _inventoryExpiryTimer?.cancel();
      if (inventory == null && active != null) {
        cachedOverview = repository.readOfflineOverview(active!.id);
        cachedInventory = repository.readOfflineInventory(active!.id);
      }
    } else if (next == DeviceNetworkState.available && _requiresRecovery) {
      final profileId = active?.id;
      if (_foreground && profileId != null) {
        unawaited(_recoverNetwork(_generation, profileId));
      }
    }
    _notify();
  }

  Future<void> _recoverNetwork(int generation, String profileId) async {
    final previous = _refreshFuture;
    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // Begin a new GET only after any prior request finishes.
      }
    }
    if (_disposed ||
        !_foreground ||
        deviceNetworkState != DeviceNetworkState.available ||
        generation != _generation ||
        active?.id != profileId) {
      return;
    }
    if (_gateway == null) {
      await activate(active!); // Cold/offline profile: recheck server version.
    } else {
      await refresh();
      if (_disposed ||
          generation != _generation ||
          deviceNetworkState != DeviceNetworkState.available) {
        return;
      }
      _startPolling();
      _scheduleAutoRefresh();
    }
  }

  Future<void> _refreshAfterResume(
    Future<void> previous, {
    required int generation,
    required int foregroundEpoch,
    required int networkEpoch,
    required int authEpoch,
  }) async {
    try {
      await previous;
    } catch (_) {
      // Follow-up still depends on the current authenticated connection.
    }
    if (_disposed ||
        !_foreground ||
        generation != _generation ||
        foregroundEpoch != _foregroundEpoch ||
        networkEpoch != _networkEpoch ||
        authEpoch != _offlineAuthEpoch ||
        _authRejectedGeneration == generation ||
        deviceNetworkState == DeviceNetworkState.unavailable) {
      return;
    }
    await refresh();
  }

  void setForeground(bool visible) {
    if (_disposed) return;
    final changed = visible != _foreground;
    final resumed = visible && changed;
    if (changed) {
      _foregroundEpoch++;
      if (!visible) {
        _haLocationInventory = null;
        _retireBackupTaskWindow();
        _storageComparisonLifetime = null;
        _interruptThresholdSamples();
      }
    }
    _foreground = visible;
    final pendingAtResume = resumed ? _refreshFuture : null;
    final resumeGeneration = _generation;
    final resumeForegroundEpoch = _foregroundEpoch;
    final resumeNetworkEpoch = _networkEpoch;
    final resumeAuthEpoch = _offlineAuthEpoch;
    if (visible) {
      if (resumed) {
        _scheduleInventoryExpiry();
        _scheduleOfflineCacheExpiry();
        unawaited(repository.pruneOfflineCaches(_inventoryClock));
        _notify();
      }
      if (resumed && deviceNetworkState != DeviceNetworkState.unavailable) {
        if (_requiresRecovery && _gateway == null && active != null) {
          unawaited(activate(active!));
        } else if (pendingAtResume != null) {
          unawaited(
            _refreshAfterResume(
              pendingAtResume,
              generation: resumeGeneration,
              foregroundEpoch: resumeForegroundEpoch,
              networkEpoch: resumeNetworkEpoch,
              authEpoch: resumeAuthEpoch,
            ),
          );
        } else {
          unawaited(refresh());
        }
      }
      _startPolling();
      _scheduleAutoRefresh();
    } else {
      _pollTimer?.cancel();
      _autoRefreshTimer?.cancel();
      _inventoryExpiryTimer?.cancel();
      _offlineCacheExpiryTimer?.cancel();
      if (changed) _notify();
    }
  }

  void _scheduleAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    final interval = autoRefreshPreference.interval;
    if (_disposed ||
        !_foreground ||
        _gateway == null ||
        active == null ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        interval == null) {
      return;
    }
    _autoRefreshTimer = Timer.periodic(interval, (_) {
      // Read errors require explicit recovery, not unbounded retries.
      if (!_disposed && _foreground && message == null) {
        unawaited(refresh());
      }
    });
  }

  void _startPolling() {
    _pollTimer?.cancel();
    if (_disposed ||
        !_foreground ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        !tasks.any((task) => task.outcome == OperationOutcome.running)) {
      return;
    }
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(_pollTasks());
    });
    unawaited(_pollTasks());
  }

  Future<void> _pollTasks() async {
    if (_disposed ||
        _pollingGeneration == _generation ||
        !_foreground ||
        deviceNetworkState == DeviceNetworkState.unavailable ||
        _gateway == null) {
      return;
    }
    final pending = tasks
        .where(
          (task) =>
              task.outcome == OperationOutcome.running &&
              !_reconcilingPowerTasks.contains(task.upid),
        )
        .toList();
    if (pending.isEmpty) return;
    final generation = _generation;
    final networkEpoch = _networkEpoch;
    final foregroundEpoch = _foregroundEpoch;
    _pollingGeneration = generation;
    final gateway = _gateway!;
    var finishedOrdinaryTask = false;
    String? authenticationFailure;
    final completedTargets = <String>[];
    final haChecks = <String, _HaPlacementCheck>{};
    final powerChecks = <String, _PowerWorkerCheck>{};
    bool currentPowerSession(ForegroundReadSession? session) =>
        session != null &&
        session.connection.authEpoch == _offlineAuthEpoch &&
        session == _foregroundReadSession;
    try {
      for (final pendingTask in pending) {
        if (generation != _generation ||
            networkEpoch != _networkEpoch ||
            _disposed ||
            !_foreground ||
            deviceNetworkState == DeviceNetworkState.unavailable) {
          break;
        }
        final upid = pendingTask.upid;
        final destination = _haMigrationDestinations[upid];
        final powerTarget = _powerActionTargets[upid];
        final haSession = destination == null ? null : _foregroundReadSession;
        final powerSession = powerTarget == null
            ? null
            : _foregroundReadSession;
        if (powerTarget != null && powerSession == null) {
          _holdUnverifiedPower(pendingTask, generation);
          continue;
        }
        if (DateTime.now().difference(pendingTask.startedAt) >=
            taskVerificationTtl) {
          if (powerTarget != null) {
            _holdUnverifiedPower(
              pendingTask,
              generation,
              reason: 'Power task verification timed out.',
            );
            continue;
          }
          final index = tasks.indexWhere(
            (task) => task.upid == pendingTask.upid,
          );
          if (index >= 0) {
            tasks[index] = pendingTask.withOutcome(
              OperationOutcome.unknown,
              detail:
                  'Task verification timed out. Verify server task history and guest state before another action.',
            );
          }
          _haMigrationDestinations.remove(upid);
          _powerActionTargets.remove(upid);
          final targets = _taskTargets.remove(upid);
          if (targets != null) {
            _pendingGuestOperations.removeAll(targets);
            _uncertainGuestOperations.addAll(targets);
          }
          finishedOrdinaryTask = true;
          _notify();
          continue;
        }
        try {
          final status = await gateway.taskStatus(pendingTask);
          if (generation != _generation || _disposed) break;
          if (powerTarget != null && !currentPowerSession(powerSession)) {
            _holdUnverifiedPower(pendingTask, generation);
            continue;
          }
          if (networkEpoch != _networkEpoch ||
              !_foreground ||
              deviceNetworkState == DeviceNetworkState.unavailable) {
            break;
          }
          if (destination != null &&
              (haSession == null || haSession != _foregroundReadSession)) {
            continue;
          }
          if (!status.isDone) continue;
          final index = tasks.indexWhere((t) => t.upid == pendingTask.upid);
          if (index < 0) continue;
          if (destination != null && haSession != null && status.succeeded) {
            // A worker OK is only HA command acceptance.
            final targets = _taskTargets[upid];
            if (targets == null) continue;
            haChecks[upid] = (
              destination: destination,
              session: haSession,
              targets: targets,
            );
            tasks[index] = pendingTask.withOutcome(
              OperationOutcome.verifyingPlacement,
              detail:
                  'HA migration request accepted. Checking guest placement.',
            );
            _notify();
            continue;
          }
          if (powerTarget != null && powerSession != null) {
            if (status.exitStatus == null) {
              _holdUnverifiedPower(pendingTask, generation);
              continue;
            }
            // Hold the target separately while the existing post-task
            // inventory read corroborates its identity and power state.
            _reconcilingPowerTasks.add(upid);
            powerChecks[upid] = (
              target: powerTarget,
              workerOk: status.succeeded,
              session: powerSession,
            );
            tasks[index] = pendingTask.withOutcome(
              OperationOutcome.running,
              detail: status.succeeded
                  ? 'Worker reported OK. Checking the guest state.'
                  : 'Worker reported failure. Checking the guest state.',
            );
            _notify();
            continue;
          }
          // The HA CLI can report an error after the manager queues the
          // command. A non-OK worker therefore does not release the hold.
          final result = destination != null
              ? OperationOutcome.unknown
              : status.succeeded
              ? OperationOutcome.succeeded
              : status.exitStatus == null
              ? OperationOutcome.unknown
              : OperationOutcome.failed;
          tasks[index] = pendingTask.withOutcome(
            result,
            detail: destination != null
                ? 'The HA worker did not confirm request acceptance. '
                      'Check guest placement in Proxmox before trying again.'
                : status.exitStatus ??
                      'Task ended without a known exit status.',
          );
          _haMigrationDestinations.remove(upid);
          _powerActionTargets.remove(upid);
          final targets = _taskTargets.remove(upid);
          if (targets != null) {
            if (result == OperationOutcome.unknown) {
              _uncertainGuestOperations.addAll(targets);
              _pendingGuestOperations.removeAll(targets);
            } else {
              // A terminal UPID is not an authoritative guest-state refresh.
              // Keep writes locked until inventory has reconciled.
              completedTargets.addAll(targets);
            }
          }
          finishedOrdinaryTask = true;
          _notify();
        } on PveFailure catch (error) {
          if (generation != _generation || _disposed) break;
          if (powerTarget != null && !currentPowerSession(powerSession)) {
            _holdUnverifiedPower(pendingTask, generation);
            continue;
          }
          if (destination != null &&
              (haSession == null || haSession != _foregroundReadSession)) {
            continue;
          }
          if (error.status == 401) {
            message = error.message;
            unawaited(_clearOfflineAfterAuth(generation));
            authenticationFailure = error.message;
            if (powerTarget != null) {
              _holdUnverifiedPower(
                pendingTask,
                generation,
                reason: 'Power task verification lost authentication.',
              );
              continue;
            }
            final index = tasks.indexWhere(
              (task) => task.upid == pendingTask.upid,
            );
            if (index >= 0) {
              tasks[index] = pendingTask.withOutcome(
                OperationOutcome.unknown,
                detail:
                    'Task verification lost authentication. Check server task history and guest state before another action.',
              );
            }
            _haMigrationDestinations.remove(upid);
            _powerActionTargets.remove(upid);
            final targets = _taskTargets.remove(upid);
            if (targets != null) {
              _pendingGuestOperations.removeAll(targets);
              _uncertainGuestOperations.addAll(targets);
            }
            finishedOrdinaryTask = true;
            _notify();
            continue;
          }
          // PVE rejects a nonexistent or invalid worker UPID with HTTP 400.
          // This scoped request already used the verified receipt, so no
          // result can be inferred from these definitive status rejections.
          if (powerTarget != null &&
              (const {400, 403, 404}.contains(error.status) ||
                  error is GuestPowerStatusUnverified)) {
            _holdUnverifiedPower(pendingTask, generation);
            continue;
          }
          if (error.status == 403 || error.status == 404) {
            final index = tasks.indexWhere(
              (task) => task.upid == pendingTask.upid,
            );
            if (index >= 0) {
              tasks[index] = pendingTask.withOutcome(
                OperationOutcome.unknown,
                detail:
                    'Task verification is unavailable. Check server task history and guest state before another action.',
              );
            }
            _haMigrationDestinations.remove(upid);
            _powerActionTargets.remove(upid);
            final targets = _taskTargets.remove(upid);
            if (targets != null) {
              _pendingGuestOperations.removeAll(targets);
              _uncertainGuestOperations.addAll(targets);
            }
            finishedOrdinaryTask = true;
            _notify();
          }
          // Other network/server failures remain unproven and retry until TTL.
        } catch (_) {
          if (generation != _generation || _disposed) break;
          if (powerTarget != null && !currentPowerSession(powerSession)) {
            _holdUnverifiedPower(pendingTask, generation);
            continue;
          }
          if (!_foreground ||
              deviceNetworkState == DeviceNetworkState.unavailable) {
            break;
          }
          // Unknown client/network failures are not evidence of task outcome.
        }
      }
    } finally {
      if (_pollingGeneration == generation) _pollingGeneration = null;
    }
    if ((finishedOrdinaryTask ||
            haChecks.isNotEmpty ||
            powerChecks.isNotEmpty) &&
        generation == _generation) {
      // A worker awaiting placement is not yet a task incident.
      if (finishedOrdinaryTask) _recordTerminalTaskIncidents(generation);
      bool canReconcile() =>
          _foreground &&
          foregroundEpoch == _foregroundEpoch &&
          networkEpoch == _networkEpoch &&
          deviceNetworkState != DeviceNetworkState.unavailable &&
          (finishedOrdinaryTask ||
              powerChecks.values.any(
                (check) => currentPowerSession(check.session),
              ) ||
              haChecks.values.any(
                (check) => check.session == _foregroundReadSession,
              ));
      var reconciled = false;
      if (canReconcile() &&
          (authenticationFailure == null || completedTargets.isNotEmpty)) {
        reconciled = await _refreshAfterTask(
          generation,
          canRefresh: canReconcile,
        );
        if (generation != _generation || _disposed) return;
      }
      if (authenticationFailure != null) {
        message = authenticationFailure;
      }
      for (final target in completedTargets) {
        if (reconciled && isInventoryWriteSafe) {
          _pendingGuestOperations.remove(target);
        } else {
          // Reconciliation failed; an operator must check the server before
          // intentionally reconnecting to re-enable the operation.
          _uncertainGuestOperations.add(target);
          _pendingGuestOperations.remove(target);
        }
      }
      for (final entry in powerChecks.entries) {
        final (:target, :workerOk, :session) = entry.value;
        final guest =
            reconciled &&
                authenticationFailure == null &&
                currentPowerSession(session) &&
                isInventoryWriteSafe
            ? _observedPowerGuest(inventory!, target.guest)
            : null;
        final expectedState = switch (target.action) {
          GuestAction.shutdown || GuestAction.stop => 'stopped',
          GuestAction.start || GuestAction.reboot => 'running',
        };
        final confirmed =
            guest != null && (!workerOk || guest.status == expectedState);
        final index = tasks.indexWhere((task) => task.upid == entry.key);
        if (index >= 0) {
          tasks[index] = tasks[index].withOutcome(
            !confirmed
                ? OperationOutcome.unknown
                : workerOk
                ? OperationOutcome.succeeded
                : OperationOutcome.failed,
            detail: workerOk
                ? confirmed
                      ? 'Worker reported OK. The guest was observed $expectedState.'
                      : 'Worker reported OK, but the expected guest state was not verified. Check Proxmox before another action.'
                : confirmed
                ? 'Worker reported failure. The guest was observed ${guest.status}.'
                : 'Worker reported failure, but the current guest state was not verified. Check Proxmox before another action.',
          );
        }
        _reconcilingPowerTasks.remove(entry.key);
        _powerActionTargets.remove(entry.key);
        final targets = _taskTargets.remove(entry.key);
        if (targets != null) {
          if (!confirmed) _uncertainGuestOperations.addAll(targets);
          _pendingGuestOperations.removeAll(targets);
        }
      }
      var unverifiedPlacement = false;
      for (final entry in haChecks.entries) {
        final check = entry.value;
        final index = tasks.indexWhere((task) => task.upid == entry.key);
        final placed =
            reconciled &&
            authenticationFailure == null &&
            check.session == _foregroundReadSession &&
            isInventoryWriteSafe &&
            _matchesHaDestination(inventory!, check.destination);
        if (index >= 0) {
          tasks[index] = tasks[index].withOutcome(
            placed ? OperationOutcome.succeeded : OperationOutcome.unknown,
            detail: placed
                ? 'HA migration request accepted. Guest observed at the selected destination.'
                : 'HA migration request accepted, but placement was not verified. '
                      'Check guest placement in Proxmox before trying again.',
          );
        }
        _haMigrationDestinations.remove(entry.key);
        _taskTargets.remove(entry.key);
        _pendingGuestOperations.removeAll(check.targets);
        if (!placed) {
          _uncertainGuestOperations.addAll(check.targets);
          unverifiedPlacement = true;
        }
      }
      if (unverifiedPlacement || powerChecks.isNotEmpty) {
        _recordTerminalTaskIncidents(generation);
      }
      _notify();
    }
    if (!tasks.any((task) => task.outcome == OperationOutcome.running)) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  void _holdUnverifiedPower(
    TrackedTask task,
    int generation, {
    String reason = 'The power task status was not verified.',
  }) {
    final index = tasks.indexWhere((current) => current.upid == task.upid);
    if (index >= 0) {
      tasks[index] = task.withOutcome(
        OperationOutcome.unknown,
        detail:
            '$reason Check Proxmox task history and guest state before another action.',
      );
    }
    _powerActionTargets.remove(task.upid);
    final targets = _taskTargets.remove(task.upid);
    if (targets != null) {
      _pendingGuestOperations.removeAll(targets);
      _uncertainGuestOperations.addAll(targets);
    }
    // Failure to verify is an incident, not a reason for another read.
    _recordTerminalTaskIncidents(generation);
    _notify();
  }

  Guest? _observedPowerGuest(Inventory snapshot, Guest original) {
    final matches = snapshot.guests
        .where((guest) => guest.vmid == original.vmid)
        .take(2);
    final nodes = snapshot.nodes
        .where((node) => node.name.trim() == original.node)
        .take(2);
    if (matches.length != 1 ||
        !Node.isExactTargetName(original.node) ||
        nodes.length != 1 ||
        nodes.single.name != original.node ||
        nodes.single.status != 'online') {
      return null;
    }
    final guest = matches.single;
    return guest.node == original.node &&
            guest.kind == original.kind &&
            guest.name == original.name &&
            !guest.isTemplate &&
            (guest.isRunning || guest.isStopped)
        ? guest
        : null;
  }

  bool _matchesHaDestination(
    Inventory observation,
    _HaMigrationDestination expected,
  ) {
    final rows = observation.guests
        .where((guest) => guest.vmid == expected.vmid)
        .take(2);
    final nodes = observation.nodes
        .where((node) => node.name.trim() == expected.node)
        .take(2);
    if (rows.length != 1 ||
        !Node.isExactTargetName(expected.node) ||
        nodes.length != 1 ||
        nodes.single.name != expected.node ||
        nodes.single.status != 'online') {
      return false;
    }
    final guest = rows.single;
    return guest.node == expected.node &&
        guest.kind == expected.kind &&
        guest.name == expected.name &&
        !guest.isTemplate;
  }

  void _recordTerminalTaskIncidents(int generation) {
    // Persist the newly terminal signal without closing other observations.
    _incidentTriage.observe(incidents);
    final newOccurrences = _captureIncidentHistory(complete: false);
    final notificationProfileId = active?.id;
    if (notificationProfileId != null) {
      unawaited(
        _maybeDeliverForegroundIncidentNotification(
          newOccurrences,
          profileId: notificationProfileId,
          generation: generation,
        ),
      );
    }
  }

  /// Do not reconcile a terminal UPID against a read started before it ended.
  Future<bool> _refreshAfterTask(
    int generation, {
    required bool Function() canRefresh,
  }) async {
    final previousRefresh = _refreshFuture;
    if (previousRefresh != null) await previousRefresh;
    if (generation != _generation || _disposed || !canRefresh()) {
      return false;
    }
    final previousRevision = _inventoryRevision;
    await refresh();
    return generation == _generation &&
        !_disposed &&
        canRefresh() &&
        _inventoryRevision > previousRevision &&
        isInventoryWriteSafe;
  }

  Future<void> deleteProfile(String id) =>
      repository.guardProfileEdit(() => _deleteProfile(id));

  Future<void> _deleteProfile(String id) async {
    if (_disposed) return;
    final credentialScope = repository.offlineCacheScope(id);
    _checkSavedCredentialContext(id, credentialScope, _generation);
    if (!_deletingProfiles.add(id)) return;
    repository.retireSavedOfflineCounts(id);
    final deletingActiveProfile = active?.id == id;
    if (deletingActiveProfile) {
      // Revoke the in-memory session immediately, before an asynchronous
      // credential deletion could race an in-flight guest preflight.
      _clearHealthWidget();
      _generation++;
      _pollTimer?.cancel();
      _autoRefreshTimer?.cancel();
      _inventoryExpiryTimer?.cancel();
      _refreshFuture = null;
      _gateway?.close();
      _gateway = null;
      _gatewayValidated = false;
      _coldTransportRetry = false;
      _offlineCacheScope = null;
      active = null;
      _favoriteGuests = const {};
      _favoriteNodes = const {};
      guestSavedViews = [];
      inventory = null;
      cachedOverview = null;
      offlineOverviewEnabled = false;
      cachedInventory = null;
      offlineInventoryEnabled = false;
      _storageComparisonLifetime = null;
      storages = [];
      serverTasks = [];
      _retireBackupTaskWindow();
      _retireForegroundEvidenceWindow();
      _retainedServerTaskIncidents = const <CockpitIncident>[];
      _incidentTriage.clear();
      incidentHistory = const <IncidentHistoryEntry>[];
      foregroundNotificationPolicy = const ForegroundNotificationPolicy();
      _lastForegroundNotificationAt = null;
      incidentNotificationMaintenanceUntil = null;
      storageMessage = null;
      serverTaskMessage = null;
      inventoryWarning = null;
      tasks.clear();
      _pendingGuestOperations.clear();
      _uncertainGuestOperations.clear();
      _taskTargets.clear();
      _powerActionTargets.clear();
      _reconcilingPowerTasks.clear();
      _haMigrationDestinations.clear();
      message = null;
      refreshing = false;
      _notify();
    }

    // On deletion failure remain disconnected: failing closed is safer than
    // silently restoring a session whose credential state is uncertain.
    final generation = _generation;
    try {
      _checkSavedCredentialContext(
        id,
        credentialScope,
        generation,
        deleting: true,
      );
      await _backgroundCheckScheduler.disable(id, clearPolicy: true);
      _checkSavedCredentialContext(
        id,
        credentialScope,
        generation,
        deleting: true,
      );
      await repository.delete(id, expectedCredentialScope: credentialScope);
      if (_disposed) return;
      profiles = repository.readProfiles();
      if (deletingActiveProfile &&
          generation == _generation &&
          active == null &&
          profiles.isNotEmpty) {
        await activate(profiles.first);
      }
      _notify();
    } catch (_) {
      if (generation == _generation) {
        message =
            'Could not remove stored connection. Check local secure storage.';
        _notify();
      }
      rethrow;
    } finally {
      _deletingProfiles.remove(id);
    }
  }

  @override
  void dispose() {
    _clearHealthWidget();
    _disposed = true;
    _retireForegroundEvidenceWindow();
    _storageComparisonLifetime = null;
    _retireBackupTaskWindow();
    _recentResources.clear();
    _recentScope = null;
    _incidentTriage.clear();
    incidentHistory = const <IncidentHistoryEntry>[];
    _generation++;
    _pollTimer?.cancel();
    _autoRefreshTimer?.cancel();
    _inventoryExpiryTimer?.cancel();
    _offlineCacheExpiryTimer?.cancel();
    _refreshFuture = null;
    _gateway?.close();
    super.dispose();
  }
}
