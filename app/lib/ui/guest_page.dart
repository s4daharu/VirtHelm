import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/backup_recovery_points.dart';
import '../core/guest_history_comparison.dart';
import '../core/guest_network.dart';
import '../core/models.dart';
import '../core/recovery_handoff.dart';
import '../core/recovery_window.dart';
import '../core/restore_archive_config.dart';
import '../core/restore_test_coverage.dart';
import '../core/restore_test_record.dart';
import '../core/snapshot_ancestry.dart';
import 'backup_recovery_point_history.dart';
import 'components.dart';
import 'guest_backup_overview_page.dart';
import 'guest_detail_section.dart';
import 'guest_migration_dialog.dart';
import 'guest_filesystems_page.dart';
import 'guest_os_page.dart';
import 'guest_power_followup.dart';
import 'guest_power_timeline_page.dart';
import 'guest_storage_relationships.dart';
import 'guest_network_page.dart';
import 'guest_notes_page.dart';
import 'guest_firewall_page.dart';
import 'history_comparison_ui.dart';
import 'inventory_presentation.dart';
import 'operation_review_dialog.dart';
import 'restore_handoff_page.dart';
import 'recovery_window_page.dart';
import 'restore_test_coverage_panel.dart';
import 'restore_test_dialog.dart';
import 'snapshot_action_dialog.dart';
import 'snapshot_ancestry_page.dart';
import 'snapshot_create_dialog.dart';
import 'template_clone_page.dart';
import 'theme.dart';

enum _RecoverySection {
  snapshots('Snapshots', Icons.restore_page_outlined),
  backups('Backups', Icons.backup_outlined),
  evidence('Backup evidence', Icons.fact_check_outlined);

  const _RecoverySection(this.label, this.icon);

  final String label;
  final IconData icon;
}

typedef _RestoreDestinationObservation = ({
  Inventory? inventory,
  List<StoragePool> storages,
  String kind,
  GuestRestorePlanRequest request,
});

class GuestPage extends StatefulWidget {
  const GuestPage({
    super.key,
    required this.controller,
    required this.guest,
    required this.profileId,
    required this.generation,
  });
  final AppController controller;
  final Guest guest;
  final String profileId;
  final int generation;

  @override
  State<GuestPage> createState() => _GuestPageState();
}

class _GuestRead<T> {
  GuestConfigObservation? scope;
  T? value;
  DateTime? loadedAt;
  String? error;
  bool loading = false;
  int sequence = 0;

  void clear() {
    sequence++;
    scope = null;
    value = null;
    loadedAt = null;
    error = null;
    loading = false;
  }
}

// Only this route's own reviewed submission can create this record. It never
// substitutes a VMID-wide block or a similar-looking Tasks row for a receipt.
final class _PagePowerAttempt {
  _PagePowerAttempt(this.scope, this.target, this.action);
  final ForegroundReadSession scope;
  final GuestPowerFollowupTarget target;
  final GuestAction action;
  bool observedHold = false;
  GuestPowerWorkerClue? worker;
}

final class _GuestArchiveConfigReview {
  final retired = Completer<void>();
  bool loading = true;
  RestoreArchiveConfigEvidence? value;
  VoidCallback? detach;

  void close() {
    if (retired.isCompleted) return;
    retired.complete();
    loading = false;
    value = null;
    detach?.call();
    detach = null;
  }
}

class _GuestPageState extends State<GuestPage> {
  _RecoverySection _recoverySection = _RecoverySection.snapshots;
  bool submitting = false;
  int _powerTargetRevision = 0;
  _PagePowerAttempt? _powerAttempt;
  bool loadingMetrics = false;
  GuestMetricTimeframe metricTimeframe = GuestMetricTimeframe.hour;
  GuestMetricSeries? metricSeries;
  ForegroundReadSession? _historySession;
  int _historyEpoch = 0;

  ForegroundReadSession? get _currentHistorySession =>
      widget.controller.guestHistorySession(
        profileId: widget.profileId,
        generation: widget.generation,
        guest: widget.guest,
      );

  bool get _hasHistorySession =>
      _historySession != null && _historySession == _currentHistorySession;

  void _clearHistory() {
    _historySession = null;
    _historyEpoch++;
    loadingMetrics = false;
    metricSeries = null;
    _metricsLoadedAt = null;
    metricError = null;
    comparisonLoading = false;
    comparisonPeer = null;
    comparisonPeerNode = null;
    comparisonSeries = null;
    comparisonInventory = null;
    comparisonError = null;
  }

  DateTime? _metricsLoadedAt;
  String? metricError;
  int? comparisonPeer;
  String? comparisonPeerNode;
  GuestMetricSeries? comparisonSeries;
  Inventory? comparisonInventory;
  bool comparisonLoading = false;
  String? comparisonError;
  final _snapshots = _GuestRead<GuestSnapshotInventory>();
  bool loadingBackupArchives = false;
  ForegroundReadSession? _archiveSession;
  int _archiveSequence = 0;
  GuestBackupArchiveInventory? backupArchiveInventory;
  GuestBackupArchiveInventory? _restoreCoverageListing;
  int _restoreCoverageEpoch = 0;
  int? _restoreCoverageArchiveSequence;
  int? _consumedWindowSequence;
  String? backupArchiveError;
  DateTime? backupArchivesLoadedAt;
  String? selectedBackupArchiveStorage;
  bool loadingRestorePlan = false;
  GuestRestorePlanPreflight? restorePlan;
  String? restorePlanError;
  GuestBackupArchive? _restoreArchive;
  DateTime? restorePlanLoadedAt;
  _RestoreDestinationObservation? _restoreDestinationObservation;
  int _restorePlanRevision = 0;
  _GuestArchiveConfigReview? _archiveConfigReview;
  final _configuration = _GuestRead<GuestConfiguration>();
  final _permissions = _GuestRead<GuestPermissionSnapshot>();
  final _configurationSearch = TextEditingController();
  bool _reportedPermissionsOnly = false;

  @override
  void initState() {
    super.initState();
    widget.controller.rememberVisibleResource(
      context,
      widget.guest,
      profileId: widget.profileId,
      generation: widget.generation,
    );
    widget.controller.addListener(_expireGuestReads);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Covering this page ends its local follow-up, including pending futures.
    if (ModalRoute.isCurrentOf(context) != true) {
      _powerAttempt = null;
      _restoreCoverageListing = null;
      _restoreCoverageEpoch++;
      _archiveConfigReview?.close();
    }
  }

  @override
  void didUpdateWidget(GuestPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_expireGuestReads);
      widget.controller.addListener(_expireGuestReads);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.profileId != widget.profileId ||
        oldWidget.generation != widget.generation ||
        oldWidget.guest.vmid != widget.guest.vmid ||
        oldWidget.guest.node != widget.guest.node ||
        oldWidget.guest.kind != widget.guest.kind) {
      _powerTargetRevision++;
      _powerAttempt = null;
      _clearHistory();
      _snapshots.clear();
      _clearArchiveRead();
    }
    _expireGuestReads();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_expireGuestReads);
    _archiveConfigReview?.close();
    _configurationSearch.dispose();
    super.dispose();
  }

  bool get _currentSession =>
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  Future<T?> _showGuestDialog<T>({
    required WidgetBuilder builder,
    bool barrierDismissible = false,
  }) => showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (dialogContext) => AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        if (!_currentSession || currentGuest() == null) {
          return AlertDialog(
            title: const Text('Confirmation expired'),
            content: const Text(
              'Connection or guest changed. Reopen the guest from the active connection.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Close'),
              ),
            ],
          );
        }
        return builder(dialogContext);
      },
    ),
  );

  Widget _operationConnectionContext() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      'Connection: ${widget.controller.active?.name ?? 'Unknown'}'
      '${widget.controller.active?.allowInvalidCertificates == true ? '\nINSECURE: server certificate verification is disabled.' : ''}',
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );

  ForegroundReadSession? _backupArchiveSession(String? storage) =>
      storage == null
      ? null
      : widget.controller.guestBackupArchiveSession(
          profileId: widget.profileId,
          generation: widget.generation,
          guest: widget.guest,
          storage: storage,
        );

  void _clearArchiveRead() {
    _archiveSequence++;
    _archiveSession = null;
    _restoreCoverageListing = null;
    _restoreCoverageArchiveSequence = null;
    loadingBackupArchives = false;
    backupArchiveInventory = null;
    backupArchivesLoadedAt = null;
    backupArchiveError = null;
    _clearRestorePlan();
  }

  void _clearRestorePlan() {
    _archiveConfigReview?.close();
    _archiveConfigReview = null;
    _restorePlanRevision++;
    loadingRestorePlan = false;
    restorePlan = null;
    _restoreArchive = null;
    restorePlanError = null;
    restorePlanLoadedAt = null;
    _restoreDestinationObservation = null;
  }

  String? _restoreVmidConflict(String kind, String node, int vmid) {
    final controller = widget.controller;
    if (controller.isProvisioningTargetBlocked(kind, node, vmid)) {
      return 'VMID $vmid has a pending or uncertain operation in VirtHelm.';
    }
    if (controller.inventory?.guests.any((guest) => guest.vmid == vmid) ??
        false) {
      return 'VMID $vmid is already visible in this cluster.';
    }
    return null;
  }

  String? _restoreDestinationExpiry() {
    final scope = _restoreDestinationObservation;
    if (scope == null) return null;
    final controller = widget.controller;
    if (controller.refreshing ||
        !identical(controller.inventory, scope.inventory) ||
        !identical(controller.storages, scope.storages)) {
      return 'The inventory or storage check changed.';
    }
    final request = scope.request;
    return _restoreVmidConflict(
      scope.kind,
      request.targetNode,
      request.targetVmid,
    );
  }

  void _expireRestoreDestination(String reason) {
    final archive = _restoreArchive;
    _clearRestorePlan();
    _restoreArchive = archive;
    restorePlanError =
        'Restore preflight expired. $reason Run another preflight.';
  }

  Guest? currentGuest() {
    if (!_currentSession) return null;
    final inv = widget.controller.inventory;
    if (inv == null) return null;
    for (final guest in inv.guests) {
      if (guest.vmid == widget.guest.vmid &&
          guest.node == widget.guest.node &&
          guest.kind == widget.guest.kind) {
        return guest;
      }
    }
    return null;
  }

  Future<void> loadMetrics() async {
    final guest = currentGuest();
    final session = _currentHistorySession;
    if (loadingMetrics ||
        comparisonLoading ||
        session == null ||
        guest == null) {
      return;
    }
    final epoch = _historyEpoch;
    bool current() => mounted && _historyEpoch == epoch && _hasHistorySession;
    setState(() {
      _historySession = session;
      loadingMetrics = true;
      metricError = null;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
    try {
      final result = await widget.controller.inspectGuestMetrics(
        profileId: widget.profileId,
        generation: widget.generation,
        guest: guest,
        timeframe: metricTimeframe,
      );
      if (!current()) return;
      setState(() {
        metricSeries = result;
        _metricsLoadedAt = result == null ? null : DateTime.now();
        if (result == null) {
          metricError =
              'Guest performance data is no longer current. Refresh and try again.';
        }
      });
    } on PveFailure catch (error) {
      if (!current()) return;
      setState(() {
        metricSeries = null;
        _metricsLoadedAt = null;
        metricError = error.message;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        metricSeries = null;
        _metricsLoadedAt = null;
        metricError = 'Could not load guest performance history.';
      });
    } finally {
      if (current()) {
        setState(() => loadingMetrics = false);
      }
    }
  }

  void selectMetricTimeframe(GuestMetricTimeframe value) {
    if (value == metricTimeframe || loadingMetrics || comparisonLoading) return;
    setState(() {
      metricTimeframe = value;
      metricSeries = null;
      _metricsLoadedAt = null;
      metricError = null;
      comparisonPeer = null;
      comparisonPeerNode = null;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
  }

  List<Guest> _comparisonPeers() {
    final controller = widget.controller;
    final inventory = controller.inventory;
    final guest = currentGuest();
    if (!_hasHistorySession ||
        !controller.isInventoryFresh ||
        controller.inventoryWarning != null ||
        controller.refreshing ||
        submitting ||
        inventory == null ||
        guest == null ||
        controller.isGuestActionBlocked(guest)) {
      return const [];
    }
    return GuestHistoryComparison.eligiblePeers(
          inventory,
          guest,
          includeOtherNodes: true,
        )
        .where((peer) => !controller.isGuestActionBlocked(peer))
        .toList(growable: false);
  }

  bool _matchesComparisonPeer(Guest guest) =>
      guest.vmid == comparisonPeer && guest.node == comparisonPeerNode;

  Future<void> _loadComparison() async {
    final primary = metricSeries;
    final peerVmid = comparisonPeer;
    final peerNode = comparisonPeerNode;
    final inventory = widget.controller.inventory;
    final timeframe = metricTimeframe;
    final peers = _comparisonPeers().where(_matchesComparisonPeer);
    if (!_hasHistorySession ||
        loadingMetrics ||
        comparisonLoading ||
        primary == null ||
        peers.length != 1 ||
        !GuestHistoryComparison.accepts(
          series: primary,
          timeframe: timeframe,
          now: DateTime.now(),
        )) {
      return;
    }
    final epoch = _historyEpoch;
    bool current() => mounted && _historyEpoch == epoch && _hasHistorySession;
    setState(() {
      comparisonLoading = true;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
    try {
      final result = await widget.controller.inspectGuestMetrics(
        profileId: widget.profileId,
        generation: widget.generation,
        guest: peers.single,
        timeframe: timeframe,
      );
      if (!current()) return;
      final stillEligible = _comparisonPeers().any(
        (guest) => guest.vmid == peerVmid && guest.node == peerNode,
      );
      setState(() {
        if (stillEligible &&
            comparisonPeer == peerVmid &&
            comparisonPeerNode == peerNode &&
            metricTimeframe == timeframe &&
            identical(primary, metricSeries) &&
            identical(inventory, widget.controller.inventory)) {
          comparisonSeries = result;
          comparisonInventory = inventory;
        }
        if (comparisonSeries == null) {
          comparisonError = 'Comparison unavailable. Refresh and try again.';
        }
      });
    } on PveFailure catch (error) {
      if (!current()) return;
      setState(() => comparisonError = error.message);
    } catch (_) {
      if (!current()) return;
      setState(() => comparisonError = 'Could not load peer guest history.');
    } finally {
      if (current()) {
        setState(() => comparisonLoading = false);
      }
    }
  }

  String _comparisonIdentity(Guest guest) =>
      'VMID ${guest.vmid} • ${guest.node}';

  Future<void> _chooseComparisonPeer(GuestMetricSeries primary) async {
    final inventory = widget.controller.inventory;
    final timeframe = metricTimeframe;
    final epoch = _historyEpoch;
    bool canChoose() =>
        mounted &&
        _hasHistorySession &&
        _historyEpoch == epoch &&
        !loadingMetrics &&
        !comparisonLoading &&
        identical(widget.controller.inventory, inventory) &&
        identical(metricSeries, primary) &&
        metricTimeframe == timeframe &&
        GuestHistoryComparison.accepts(
          series: primary,
          timeframe: timeframe,
          now: DateTime.now(),
        );
    if (!canChoose()) return;
    final peers = _comparisonPeers();
    if (peers.isEmpty) return;
    peers.sort((a, b) {
      final aLocal = a.node == widget.guest.node;
      final bLocal = b.node == widget.guest.node;
      if (aLocal != bLocal) return aLocal ? -1 : 1;
      final nodeOrder = a.node.compareTo(b.node);
      if (nodeOrder != 0) return nodeOrder;
      final nameOrder = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return nameOrder == 0 ? a.vmid.compareTo(b.vmid) : nameOrder;
    });
    final selected = await showHistoryPeerPicker<Guest>(
      context: context,
      title: 'Choose peer guest',
      searchLabel: 'Name, VMID or node',
      emptyLabel: 'No matching peer guests',
      keyPrefix: 'guest',
      changes: widget.controller,
      peers: peers,
      currentPeers: () => canChoose() ? _comparisonPeers().toSet() : const {},
      name: (peer) => peer.name,
      identity: _comparisonIdentity,
      choiceKey: (peer) => '${peer.vmid}-${peer.node}',
      isSelected: _matchesComparisonPeer,
    );
    if (!mounted || selected == null || !canChoose()) return;
    if (_matchesComparisonPeer(selected)) return;
    setState(() {
      comparisonPeer = selected.vmid;
      comparisonPeerNode = selected.node;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
  }

  Widget _comparisonCard(GuestMetricSeries primary) {
    final peers = _comparisonPeers();
    final selected = peers.where(_matchesComparisonPeer).firstOrNull;
    final source = currentGuest();
    final now = DateTime.now();
    final ready = GuestHistoryComparison.accepts(
      series: primary,
      timeframe: metricTimeframe,
      now: now,
    );
    final other = identical(comparisonInventory, widget.controller.inventory)
        ? comparisonSeries
        : null;
    final result = ready && selected != null && other != null && !loadingMetrics
        ? GuestHistoryComparison.evaluate(
            primary: primary,
            peer: other,
            timeframe: metricTimeframe,
            now: now,
          )
        : null;
    return GuestDetailSection(
      key: const Key('guest-history-comparison'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Compare guest history',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              'Compare CPU and memory percentages on matching RRD timestamps. '
              'Peer history is requested only when you choose to compare.',
            ),
            if (peers.isEmpty || !ready)
              const Text(
                'Comparison requires fresh inventory, another uniquely '
                'visible running same-kind guest on an online node and recent history.',
              )
            else ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('guest-comparison-peer'),
                onPressed: loadingMetrics || comparisonLoading
                    ? null
                    : () => _chooseComparisonPeer(primary),
                icon: const Icon(Icons.manage_search_rounded),
                label: Text(
                  selected == null
                      ? 'Choose peer guest'
                      : '${selected.name}\n${_comparisonIdentity(selected)}',
                ),
              ),
              const SizedBox(height: 6),
              FilledButton.tonal(
                key: const Key('load-guest-comparison'),
                onPressed:
                    selected == null || loadingMetrics || comparisonLoading
                    ? null
                    : _loadComparison,
                child: Text(
                  comparisonLoading ? 'Loading peer…' : 'Compare history',
                ),
              ),
            ],
            if (comparisonError != null) Text(comparisonError!),
            if (comparisonSeries != null && other == null)
              const Text(
                'Inventory changed. Compare again for current evidence.',
              ),
            if (other != null && result == null)
              const Text(
                'Comparison unavailable: no sufficiently matched history.',
              ),
            if (result != null && source != null && selected != null) ...[
              const Divider(),
              SectionHeading(
                title: '${result.sampleCount} matched RRD samples',
              ),
              Text(
                'From ${matchedHistoryTime(result.first)} UTC\n'
                'To ${matchedHistoryTime(result.last)} UTC',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              HistoryComparisonReading(
                name: source.name,
                role: 'This guest',
                identity: _comparisonIdentity(source),
                cpu: result.primaryCpu,
                memory: result.primaryMemory,
              ),
              HistoryComparisonReading(
                name: selected.name,
                role: 'Peer',
                identity: _comparisonIdentity(selected),
                cpu: result.peerCpu,
                memory: result.peerMemory,
              ),
              const Text(
                'Paired sample means only, not time-weighted utilization, '
                'absolute capacity, a forecast or a placement recommendation.',
              ),
            ],
          ],
        ),
      ),
    );
  }

  GuestConfigObservation? _currentConfigurationScope(Guest? guest) =>
      guest == null
      ? null
      : widget.controller.guestConfigurationScope(
          profileId: widget.profileId,
          generation: widget.generation,
          guest: guest,
        );

  GuestConfigObservation? _currentPermissionsScope(Guest? guest) =>
      guest == null
      ? null
      : widget.controller.guestPermissionsScope(
          profileId: widget.profileId,
          generation: widget.generation,
          guest: guest,
        );

  void _expireGuestReads() {
    _observePowerHold();
    final refreshingCoverage = widget.controller.refreshing;
    final clearCoverageFilter =
        refreshingCoverage && _restoreCoverageListing != null;
    if (refreshingCoverage) {
      _restoreCoverageEpoch++;
      _restoreCoverageArchiveSequence = null;
    }
    final configScope = _configuration.scope;
    final accessScope = _permissions.scope;
    final clearHistory = _historySession != null && !_hasHistorySession;
    final clearArchive =
        _archiveSession != null &&
        _archiveSession != _backupArchiveSession(selectedBackupArchiveStorage);
    final clearSnapshots =
        _snapshots.scope != null && _snapshots.scope != _currentSnapshotScope();
    final restoreExpiry = _restoreDestinationExpiry();
    if (!clearSnapshots &&
        !clearHistory &&
        !clearArchive &&
        !clearCoverageFilter &&
        restoreExpiry == null &&
        configScope == null &&
        accessScope == null) {
      return;
    }
    final guest = currentGuest();
    final clearConfig =
        configScope != null && configScope != _currentConfigurationScope(guest);
    final clearPermissions =
        accessScope != null && accessScope != _currentPermissionsScope(guest);
    if (!clearSnapshots &&
        !clearHistory &&
        !clearArchive &&
        !clearCoverageFilter &&
        restoreExpiry == null &&
        !clearConfig &&
        !clearPermissions) {
      return;
    }
    if (clearConfig) _configurationSearch.clear();
    setState(() {
      if (clearCoverageFilter) _restoreCoverageListing = null;
      if (clearHistory) _clearHistory();
      if (clearSnapshots) _snapshots.clear();
      if (clearArchive) {
        _clearArchiveRead();
      } else if (restoreExpiry != null) {
        _expireRestoreDestination(restoreExpiry);
      }
      if (clearConfig) _configuration.clear();
      if (clearPermissions) {
        _permissions.clear();
        _reportedPermissionsOnly = false;
      }
    });
  }

  Future<void> _readGuestReport<T>({
    required _GuestRead<T> state,
    required GuestConfigObservation? Function(Guest?) currentScope,
    required Future<T?> Function(GuestConfigObservation) read,
    required String emptyMessage,
    required String errorMessage,
  }) async {
    final scope = currentScope(currentGuest());
    if (state.loading || scope == null) return;
    final request = ++state.sequence;
    setState(() {
      state.scope = scope;
      state.loading = true;
      state.error = null;
    });
    T? result;
    String? error;
    try {
      result = await read(scope);
      if (result == null) error = emptyMessage;
    } on PveFailure catch (failure) {
      error = failure.message;
    } catch (_) {
      error = errorMessage;
    }
    if (!mounted ||
        state.sequence != request ||
        scope != currentScope(currentGuest())) {
      return;
    }
    setState(() {
      state.value = result;
      state.loadedAt = result == null ? null : DateTime.now();
      state.error = error;
      state.loading = false;
    });
  }

  Future<void> loadConfiguration() => _readGuestReport(
    state: _configuration,
    currentScope: _currentConfigurationScope,
    read: widget.controller.inspectGuestConfiguration,
    emptyMessage: 'No current configuration returned.',
    errorMessage: 'Could not load guest configuration.',
  );

  Future<void> loadPermissions() => _readGuestReport(
    state: _permissions,
    currentScope: _currentPermissionsScope,
    read: widget.controller.inspectGuestPermissions,
    emptyMessage: 'No current permission report returned.',
    errorMessage: 'Could not load guest permission hints.',
  );

  GuestSnapshotScope? _currentSnapshotScope() =>
      widget.controller.guestSnapshotScope(
        profileId: widget.profileId,
        generation: widget.generation,
        guest: widget.guest,
      );

  Future<void> loadSnapshots() => _readGuestReport(
    state: _snapshots,
    currentScope: (_) => _currentSnapshotScope(),
    read: (scope) => widget.controller.inspectGuestSnapshots(
      profileId: scope.session.profileId,
      generation: scope.session.generation,
      guest: scope.guest,
    ),
    emptyMessage: 'Snapshot inventory is no longer current. Load it again.',
    errorMessage: 'Could not load guest snapshots.',
  );

  Future<void> loadBackupArchives() async {
    final guest = currentGuest();
    if (loadingBackupArchives || !_currentSession || guest == null) return;
    final storages = _backupStorageIds(guest);
    var storage = selectedBackupArchiveStorage;
    if (storage == null || !storages.contains(storage)) {
      storage = storages.length == 1 ? storages.single : null;
    }
    if (storage == null) {
      setState(() {
        _clearArchiveRead();
        backupArchiveError =
            'Choose one backup storage before loading archives.';
      });
      return;
    }

    final session = _backupArchiveSession(storage);
    if (session == null) return;
    final sequence = ++_archiveSequence;
    final coverageEpoch = _restoreCoverageEpoch;
    bool current() =>
        mounted &&
        _archiveSequence == sequence &&
        _backupArchiveSession(storage) == session;
    setState(() {
      _archiveSession = session;
      _restoreCoverageListing = null;
      _restoreCoverageArchiveSequence = null;
      loadingBackupArchives = true;
      selectedBackupArchiveStorage = storage;
      backupArchiveInventory = null;
      backupArchivesLoadedAt = null;
      backupArchiveError = null;
      _clearRestorePlan();
    });
    try {
      final result = await widget.controller.inspectGuestBackupArchives(
        profileId: widget.profileId,
        generation: widget.generation,
        guest: guest,
        storage: storage,
      );
      if (!current()) return;
      setState(() {
        backupArchiveInventory = result;
        if (result != null &&
            coverageEpoch == _restoreCoverageEpoch &&
            !widget.controller.refreshing) {
          _restoreCoverageArchiveSequence = sequence;
        }
        backupArchivesLoadedAt = result == null ? null : DateTime.now();
        if (result == null) {
          backupArchiveError =
              'Backup archive data is no longer current. Refresh and try again.';
        }
      });
    } on PveFailure catch (error) {
      if (!current()) return;
      setState(() {
        backupArchiveInventory = null;
        backupArchivesLoadedAt = null;
        backupArchiveError = error.message;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        backupArchiveInventory = null;
        backupArchivesLoadedAt = null;
        backupArchiveError = 'Could not load backup archives.';
      });
    } finally {
      if (current()) {
        setState(() => loadingBackupArchives = false);
      }
    }
  }

  Future<void> _openSnapshotCreate(Guest source) async {
    if (!mounted) return;
    final pageRoute = ModalRoute.of(context);
    bool isOpen() => mounted && _currentSession && pageRoute?.isCurrent == true;
    if (!isOpen() || submitting || source.isTemplate) {
      return;
    }
    if (!source.isRunning && !source.isStopped) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Refresh the guest before taking a snapshot.'),
        ),
      );
      return;
    }

    final scope = _currentSnapshotScope();
    if (scope == null || !identical(scope.guest, source)) return;

    String? blockedReason() {
      if (!mounted || !_currentSession) {
        return 'Connection changed. Reopen the guest before reviewing.';
      }
      final guest = currentGuest();
      final guard = _guardReason(
        guest,
        guest != null && widget.controller.isGuestActionBlocked(guest),
      );
      if (guard != null) return guard;
      if (!identical(guest, source) || _currentSnapshotScope() != scope) {
        return 'Guest or inventory changed. Refresh before reviewing again.';
      }
      return null;
    }

    FocusScope.of(context).unfocus();
    final snapshotName = await _showGuestDialog<String>(
      builder: (_) => GuestSnapshotCreateDialog(
        controller: widget.controller,
        scope: scope,
        blockedReason: blockedReason,
        connection: _operationConnectionContext(),
      ),
    );
    if (!isOpen() || snapshotName == null || blockedReason() != null) return;

    setState(() => submitting = true);
    try {
      await widget.controller.runGuestSnapshotCreate(
        source,
        GuestSnapshotCreateRequest(name: snapshotName),
        profileId: widget.profileId,
        generation: widget.generation,
        isOpen: isOpen,
      );
      if (!mounted || !_currentSession) return;
      setState(() {
        _snapshots.clear();
      });
      if (!isOpen()) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Snapshot task submitted. Check Tasks, then refresh snapshots after completion.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted || !isOpen()) return;
      final message = error is PveFailure
          ? error.message
          : 'Could not submit snapshot.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && _currentSession) setState(() => submitting = false);
    }
  }

  String? _snapshotMutationBlockedReason(
    Guest guest,
    GuestSnapshot snapshot,
    GuestSnapshotAction action,
  ) {
    if (!_currentSession) return 'Connection or guest changed.';
    if (snapshot.isCurrent) {
      return 'The current state is not a snapshot target.';
    }
    final validationError = snapshot.mutationValidationError;
    if (validationError != null) return validationError;
    if (guest.isTemplate) {
      return 'Template snapshots are not exposed by this guarded workflow.';
    }
    if (submitting) return 'Another snapshot action is already submitting.';
    if (widget.controller.refreshing) {
      return 'Wait for the live refresh to finish before acting on a snapshot.';
    }
    if (!widget.controller.isInventoryWriteSafe) {
      return 'Refresh a clean live inventory before acting on a snapshot.';
    }
    if (widget.controller.isGuestActionBlocked(guest)) {
      return 'An operation for this guest is pending or has an unknown outcome.';
    }
    if (action == GuestSnapshotAction.rollback) {
      if (!guest.isStopped) {
        return 'Stop the guest and refresh before rolling back a snapshot.';
      }
      if (snapshot.includesMemory == true) {
        return 'QEMU RAM-state snapshots require a separate power-aware '
            'rollback workflow.';
      }
    } else if (!guest.isRunning && !guest.isStopped) {
      return 'Refresh the guest before deleting a snapshot; its state is unknown.';
    }
    return null;
  }

  Future<void> _openSnapshotActions(Guest guest, GuestSnapshot snapshot) async {
    final reviewedInventory = widget.controller.inventory;
    final scope = _snapshots.scope;
    final reviewedSnapshots = _snapshots.value;
    final sequence = _snapshots.sequence;
    if (reviewedInventory == null ||
        scope == null ||
        reviewedSnapshots == null ||
        !reviewedSnapshots.isComplete) {
      return;
    }
    bool isReviewCurrent() =>
        mounted &&
        scope == _currentSnapshotScope() &&
        scope == _snapshots.scope &&
        sequence == _snapshots.sequence &&
        identical(reviewedSnapshots, _snapshots.value) &&
        identical(widget.controller.inventory, reviewedInventory) &&
        identical(currentGuest(), guest);
    if (snapshot.isCurrent || !isReviewCurrent() || submitting) return;
    final action = await showModalBottomSheet<GuestSnapshotAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          if (!isReviewCurrent()) {
            return SafeArea(
              key: const Key('guest-snapshot-actions-expired'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Snapshot actions expired'),
                          SizedBox(height: 8),
                          Text(
                            'Guest or inventory changed. Reopen snapshot actions.',
                          ),
                        ],
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            );
          }
          final scheme = Theme.of(context).colorScheme;
          final rollbackReason = _snapshotMutationBlockedReason(
            guest,
            snapshot,
            GuestSnapshotAction.rollback,
          );
          final deleteReason = _snapshotMutationBlockedReason(
            guest,
            snapshot,
            GuestSnapshotAction.delete,
          );
          return SafeArea(
            child: SingleChildScrollView(
              key: const Key('guest-snapshot-actions'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: const Icon(Icons.history_rounded),
                    title: Text(snapshot.name),
                    subtitle: Text(_snapshotSubtitle(snapshot)),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    key: const Key('guest-snapshot-rollback-action'),
                    enabled: rollbackReason == null,
                    leading: Icon(
                      Icons.settings_backup_restore_rounded,
                      color: rollbackReason == null ? scheme.error : null,
                    ),
                    title: const Text('Roll back to this snapshot'),
                    subtitle: Text(
                      rollbackReason ??
                          'Requires a stopped guest. Later changes are lost.',
                    ),
                    onTap: rollbackReason == null
                        ? () => Navigator.pop(
                            sheetContext,
                            GuestSnapshotAction.rollback,
                          )
                        : null,
                  ),
                  ListTile(
                    key: const Key('guest-snapshot-delete-action'),
                    enabled: deleteReason == null,
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: deleteReason == null ? scheme.error : null,
                    ),
                    title: const Text('Delete this snapshot'),
                    subtitle: Text(
                      deleteReason ?? 'Permanently removes the snapshot.',
                    ),
                    onTap: deleteReason == null
                        ? () => Navigator.pop(
                            sheetContext,
                            GuestSnapshotAction.delete,
                          )
                        : null,
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || !isReviewCurrent() || action == null) return;
    await _openSnapshotConfirmation(
      guest,
      snapshot,
      action,
      reviewedInventory,
      isReviewCurrent,
    );
  }

  Future<void> _openSnapshotConfirmation(
    Guest guest,
    GuestSnapshot snapshot,
    GuestSnapshotAction action,
    Inventory reviewedInventory,
    bool Function() isReviewCurrent,
  ) async {
    if (!mounted) return;
    final pageRoute = ModalRoute.of(context);
    bool isOpen() => mounted && _currentSession && pageRoute?.isCurrent == true;
    if (!isOpen()) return;
    final initialBlocked = _snapshotMutationBlockedReason(
      guest,
      snapshot,
      action,
    );
    if (initialBlocked != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(initialBlocked)));
      return;
    }
    FocusScope.of(context).unfocus();
    String? confirmationBlock() {
      final current = currentGuest();
      if (current == null) return 'Guest is no longer current.';
      if (!identical(widget.controller.inventory, reviewedInventory) ||
          !identical(current, guest)) {
        return 'Inventory changed. Review the snapshot again.';
      }
      if (!isReviewCurrent()) {
        return 'Snapshot review expired. Load snapshots again.';
      }
      return _snapshotMutationBlockedReason(current, snapshot, action);
    }

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => GuestSnapshotActionDialog(
        controller: widget.controller,
        isCurrent: () => _currentSession && currentGuest() != null,
        blockedReason: confirmationBlock,
        guest: guest,
        snapshot: snapshot,
        action: action,
      ),
    );
    if (!isOpen() || confirmed != true || confirmationBlock() != null) {
      return;
    }
    final current = currentGuest();
    if (current == null) return;

    setState(() => submitting = true);
    try {
      if (action == GuestSnapshotAction.rollback) {
        await widget.controller.runGuestSnapshotRollback(
          current,
          snapshot,
          profileId: widget.profileId,
          generation: widget.generation,
        );
      } else {
        await widget.controller.runGuestSnapshotDelete(
          current,
          snapshot,
          profileId: widget.profileId,
          generation: widget.generation,
        );
      }
      if (!mounted || !_currentSession) return;
      setState(() {
        _snapshots.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == GuestSnapshotAction.rollback
                ? 'Rollback task submitted. Check Tasks; the guest may remain '
                      'stopped until you start it.'
                : 'Snapshot delete task submitted. Check Tasks, then refresh '
                      'snapshots after completion.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted || !_currentSession) return;
      final message = error is PveFailure
          ? error.message
          : 'Could not submit the snapshot action.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && _currentSession) setState(() => submitting = false);
    }
  }

  List<String> _backupStorageIds(Guest? guest) {
    if (guest == null || !_currentSession) return const <String>[];
    final result = widget.controller.storages
        .where(
          (storage) =>
              storage.node == guest.node &&
              storage.enabled == true &&
              storage.active == true &&
              storage.contentTypes.contains('backup'),
        )
        .map((storage) => storage.id)
        .toSet()
        .toList();
    result.sort();
    return result;
  }

  List<String> _restoreTargetStorageIds(Guest? guest) {
    if (guest == null || !_currentSession) return const <String>[];
    final requiredContent = guest.kind == 'qemu' ? 'images' : 'rootdir';
    final result = widget.controller.storages
        .where(
          (storage) =>
              storage.node == guest.node &&
              storage.enabled == true &&
              storage.active == true &&
              storage.contentTypes.contains(requiredContent),
        )
        .map((storage) => storage.id)
        .toSet()
        .toList();
    result.sort();
    return result;
  }

  Future<void> _openRestorePlan(
    Guest source,
    GuestBackupArchive archive,
  ) async {
    final reviewRoute = ModalRoute.of(context);
    if (!_currentSession ||
        loadingRestorePlan ||
        submitting ||
        reviewRoute?.isCurrent != true) {
      return;
    }
    final targetStorages = _restoreTargetStorageIds(source);
    if (targetStorages.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No active ${source.kind == 'qemu' ? 'images' : 'rootdir'} storage is visible on ${source.node}.',
          ),
        ),
      );
      return;
    }

    final controller = widget.controller;
    final reviewedInventory = controller.inventory;
    final reviewedStorages = controller.storages;
    final reviewedArchives = backupArchiveInventory;
    final reviewedRevision = _restorePlanRevision;
    var vmidText = '';
    String? selectedStorage = targetStorages.length == 1
        ? targetStorages.single
        : null;
    String? expiration;

    String? reviewBlock() {
      if (!mounted || !_currentSession || currentGuest() == null) {
        return 'Connection or guest changed. Reopen the guest from the active connection.';
      }
      if (!identical(widget.controller, controller) ||
          !identical(currentGuest(), source) ||
          controller.refreshing ||
          !identical(reviewedInventory, controller.inventory)) {
        return 'Guest or inventory changed. Open the archive again.';
      }
      if (loadingBackupArchives ||
          _archiveSession == null ||
          _backupArchiveSession(archive.storage) != _archiveSession ||
          reviewedRevision != _restorePlanRevision ||
          !identical(backupArchiveInventory, reviewedArchives) ||
          reviewedArchives?.archives.contains(archive) != true ||
          !_backupStorageIds(source).contains(archive.storage)) {
        return 'The archive listing changed. Reload archives and plan again.';
      }
      if (controller.isDeviceOffline) {
        return 'Network unavailable. Reconnect and open the archive again.';
      }
      if (!identical(reviewedStorages, controller.storages) ||
          !listEquals(targetStorages, _restoreTargetStorageIds(source))) {
        return 'Available target storage changed. Open the archive again.';
      }
      if (loadingRestorePlan || submitting) {
        return 'Another operation is in progress.';
      }
      return null;
    }

    final initialBlock = reviewBlock();
    if (initialBlock != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(initialBlock)));
      return;
    }

    final request = await showDialog<GuestRestorePlanRequest>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final blocked = expiration ??= reviewBlock();
            if (blocked != null) {
              return OperationReviewExpired(
                reason: blocked,
                dismissLabel: 'Close',
              );
            }
            final theme = Theme.of(context);
            final text = vmidText.trim();
            final vmid = RegExp(r'^\d{1,9}$').hasMatch(text)
                ? int.tryParse(text)
                : null;
            final vmidError = text.isEmpty
                ? null
                : vmid == null || vmid < 100 || vmid > 999999999
                ? 'Enter a VMID from 100 to 999999999.'
                : vmid == source.vmid
                ? 'Choose a VMID different from the source.'
                : _restoreVmidConflict(source.kind, source.node, vmid);
            final storage = selectedStorage;
            final candidate =
                vmid != null && vmidError == null && storage != null
                ? GuestRestorePlanRequest(
                    targetNode: source.node,
                    targetVmid: vmid,
                    targetStorage: storage,
                  ).normalized()
                : null;
            return OperationReviewDialog(
              title: 'Plan restore target',
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  key: const Key('guest-restore-plan-submit'),
                  onPressed: candidate?.isValid != true
                      ? null
                      : () {
                          if (ModalRoute.of(dialogContext)?.isCurrent != true) {
                            return;
                          }
                          final blocked = expiration ??= reviewBlock();
                          if (blocked != null) {
                            setDialogState(() {});
                            return;
                          }
                          // Queued taps must not reuse an old field value or
                          // a VMID claimed since the last dialog rebuild.
                          if (int.tryParse(vmidText.trim()) !=
                                  candidate!.targetVmid ||
                              selectedStorage != candidate.targetStorage ||
                              _restoreVmidConflict(
                                    source.kind,
                                    source.node,
                                    candidate.targetVmid,
                                  ) !=
                                  null) {
                            setDialogState(() {});
                            return;
                          }
                          Navigator.of(dialogContext).pop(candidate);
                        },
                  child: const Text('Run preflight'),
                ),
              ],
              children: [
                Text('Source archive', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(archive.displayName, style: theme.textTheme.titleSmall),
                Text('Storage: ${archive.storage}'),
                Text(
                  '${source.kind.toUpperCase()} • VMID ${source.vmid} • ${source.node}',
                ),
                const SizedBox(height: 10),
                _operationConnectionContext(),
                const Text(
                  'Read-only. VirtHelm will not submit a restore request.',
                ),
                const Divider(height: 24),
                Semantics(
                  header: true,
                  child: Text('Destination', style: theme.textTheme.titleSmall),
                ),
                Text(
                  'Same node: ${source.node}. Choose a different, free VMID.',
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const Key('guest-restore-target-vmid'),
                  initialValue: vmidText,
                  keyboardType: TextInputType.number,
                  maxLength: 9,
                  decoration: InputDecoration(
                    labelText: 'Alternate VMID',
                    border: const OutlineInputBorder(),
                    errorMaxLines: 4,
                    errorText: vmidError,
                    counterText: '',
                  ),
                  onChanged: (value) => setDialogState(() => vmidText = value),
                ),
                const SizedBox(height: 14),
                Text('Target storage', style: theme.textTheme.labelLarge),
                if (targetStorages.length == 1)
                  ListTile(
                    key: const Key('guest-restore-target-storage'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.storage_outlined),
                    title: Text(targetStorages.single),
                    subtitle: const Text('Only compatible destination'),
                  )
                else
                  RadioGroup<String>(
                    groupValue: selectedStorage,
                    onChanged: (value) =>
                        setDialogState(() => selectedStorage = value),
                    child: Column(
                      key: const Key('guest-restore-target-storage'),
                      children: [
                        for (final target in targetStorages)
                          RadioListTile<String>(
                            key: ValueKey('guest-restore-storage-$target'),
                            value: target,
                            selected: target == selectedStorage,
                            contentPadding: EdgeInsets.zero,
                            title: Text(target),
                          ),
                      ],
                    ),
                  ),
                if (candidate?.validationError case final error?)
                  Text(error, style: TextStyle(color: theme.colorScheme.error)),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('What preflight checks'),
                  children: const [
                    Text(
                      'VirtHelm rechecks the archive, cluster inventory, storage and '
                      'exact source and destination permissions. Archive size is not '
                      'a restored-disk allocation estimate.',
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
    if (request == null ||
        expiration != null ||
        reviewRoute?.isCurrent != true ||
        reviewBlock() != null ||
        _restoreVmidConflict(
              source.kind,
              request.targetNode,
              request.targetVmid,
            ) !=
            null) {
      return;
    }

    setState(() {
      _clearRestorePlan();
      loadingRestorePlan = true;
      _restoreArchive = archive;
      _restoreDestinationObservation = (
        inventory: reviewedInventory,
        storages: reviewedStorages,
        kind: source.kind,
        request: request,
      );
    });
    final revision = _restorePlanRevision;
    final reviewedArchiveSession = _archiveSession;
    final routeTransition = reviewRoute?.secondaryAnimation;
    var routeWasCovered = false;
    void observeCover(AnimationStatus _) {
      if (reviewRoute?.isCurrent != true) routeWasCovered = true;
    }

    routeTransition?.addStatusListener(observeCover);

    // Read by the controller before and after each GET. This lease cannot
    // change the review, launch another read or clear another route's state.
    bool reviewIsCurrent() =>
        mounted &&
        !routeWasCovered &&
        reviewRoute?.isCurrent == true &&
        identical(widget.controller, controller) &&
        _currentSession &&
        revision == _restorePlanRevision &&
        identical(currentGuest(), source) &&
        identical(_restoreArchive, archive) &&
        identical(backupArchiveInventory, reviewedArchives) &&
        reviewedArchiveSession != null &&
        _backupArchiveSession(archive.storage) == reviewedArchiveSession &&
        _restoreDestinationExpiry() == null;

    bool acceptsResult() {
      if (!mounted || !_currentSession || revision != _restorePlanRevision) {
        return false;
      }
      if (reviewedArchiveSession == null ||
          _backupArchiveSession(archive.storage) != reviewedArchiveSession) {
        setState(_clearArchiveRead);
        return false;
      }
      if (_restoreDestinationExpiry() case final reason?) {
        setState(() => _expireRestoreDestination(reason));
        return false;
      }
      return reviewIsCurrent();
    }

    try {
      final result = await controller.inspectGuestRestorePlan(
        profileId: widget.profileId,
        generation: widget.generation,
        guest: source,
        archive: archive,
        request: request,
        reviewIsCurrent: reviewIsCurrent,
      );
      if (!acceptsResult()) return;
      setState(() {
        restorePlan = result;
        restorePlanLoadedAt = result == null ? null : DateTime.now();
        if (result == null) {
          restorePlanError =
              'Restore preflight is no longer current. Refresh and review the archive again.';
        }
      });
    } on PveFailure catch (error) {
      if (!acceptsResult()) return;
      setState(() {
        restorePlan = null;
        restorePlanLoadedAt = null;
        restorePlanError = error.message;
      });
    } catch (_) {
      if (!acceptsResult()) return;
      setState(() {
        restorePlan = null;
        restorePlanLoadedAt = null;
        restorePlanError = 'Could not complete restore preflight.';
      });
    } finally {
      routeTransition?.removeStatusListener(observeCover);
      if (mounted && _currentSession && revision == _restorePlanRevision) {
        final expired = !reviewIsCurrent();
        setState(() {
          loadingRestorePlan = false;
          if (expired) {
            restorePlanError =
                'Restore preflight is no longer current. Refresh and review the archive again.';
          }
        });
      }
    }
  }

  Future<void> _openBackup(Guest source) async {
    final controller = widget.controller;
    final reviewedInventory = controller.inventory;
    final connection = controller.active;
    final storages = _backupStorageIds(source);
    var selection = storages.length == 1 ? storages.single : null;
    String? expiration;

    String? checkReview() {
      if (!mounted ||
          !identical(controller, widget.controller) ||
          !_currentSession) {
        return 'Connection or guest changed. Reopen the guest from the active connection.';
      }
      final current = currentGuest();
      if (current == null) {
        return 'Connection or guest changed. Reopen the guest from the active connection.';
      }
      final active = controller.active;
      if (active?.endpoint != connection?.endpoint ||
          active?.allowInvalidCertificates !=
              connection?.allowInvalidCertificates) {
        return 'Connection security changed. Reopen the backup review.';
      }
      if (submitting) return 'Another action is being submitted.';
      final blocked = _writeBlockReason(
        source,
        controller.isGuestActionBlocked(source),
      );
      if (blocked != null) return blocked;
      if (reviewedInventory == null ||
          !identical(controller.inventory, reviewedInventory) ||
          !identical(current, source)) {
        return 'Guest or inventory changed. Reopen the backup review.';
      }
      if (source.isTemplate || (!source.isRunning && !source.isStopped)) {
        return 'Backup requires a running or stopped guest that is not a template.';
      }
      if (storages.isEmpty) {
        return 'No active backup-capable storage is visible on this guest node.';
      }
      if (!listEquals(storages, _backupStorageIds(source))) {
        return 'Available storage changed. Reopen the backup review.';
      }
      return null;
    }

    final initialBlock = checkReview();
    if (initialBlock != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(initialBlock)));
      return;
    }

    FocusScope.of(context).unfocus();
    final destination = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final blocked = expiration ??= checkReview();
            if (blocked != null) {
              return OperationReviewExpired(
                reason: blocked,
                dismissLabel: 'Close',
              );
            }
            final theme = Theme.of(context);
            final colors = theme.colorScheme;
            return OperationReviewDialog(
              title: 'Review backup',
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  key: const Key('guest-backup-submit'),
                  onPressed: selection == null
                      ? null
                      : () {
                          if (ModalRoute.of(dialogContext)?.isCurrent != true) {
                            return;
                          }
                          final blocked = expiration ??= checkReview();
                          if (blocked == null) {
                            Navigator.of(dialogContext).pop(selection);
                          } else {
                            setDialogState(() {});
                          }
                        },
                  child: const Text('Start backup'),
                ),
              ],
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(source.name, style: theme.textTheme.titleSmall),
                          const SizedBox(height: 4),
                          Text(
                            '${source.kind.toUpperCase()} • VMID ${source.vmid}\n'
                            'Node: ${source.node} • ${source.isRunning ? 'Running' : 'Stopped'}',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                _operationConnectionContext(),
                const Text(
                  'Proxmox will run one backup in snapshot mode. '
                  'A successful task does not verify the archive or prove it can be restored.',
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text(
                    'Destination storage',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(height: 6),
                if (storages.length == 1)
                  ListTile(
                    key: const Key('guest-backup-storage'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.storage_rounded),
                    title: Text(storages.single),
                    subtitle: const Text('Only available destination'),
                  )
                else ...[
                  const Text('Choose one storage on this node to continue.'),
                  RadioGroup<String>(
                    groupValue: selection,
                    onChanged: (value) =>
                        setDialogState(() => selection = value),
                    child: Column(
                      key: const Key('guest-backup-storage'),
                      children: [
                        for (final storage in storages)
                          RadioListTile<String>(
                            key: ValueKey('guest-backup-choice-$storage'),
                            value: storage,
                            contentPadding: EdgeInsets.zero,
                            selected: storage == selection,
                            title: Text(storage),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Safety checks'),
                  children: const [
                    Text(
                      'Before submitting, VirtHelm rechecks this guest and its state, '
                      'VM.Backup, storage availability and Datastore.AllocateSpace. '
                      'It never retries the write automatically.',
                    ),
                    SizedBox(height: 8),
                    Text(
                      'No pruning, retention changes, hooks or performance tuning '
                      'are requested. Restore execution is not available.',
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
    if (destination == null ||
        destination != selection ||
        expiration != null ||
        checkReview() != null) {
      return;
    }

    setState(() => submitting = true);
    try {
      await widget.controller.runGuestBackup(
        source,
        GuestBackupRequest(storage: destination),
        profileId: widget.profileId,
        generation: widget.generation,
      );
      if (!mounted || !_currentSession) return;
      setState(() {
        selectedBackupArchiveStorage = destination;
        _clearArchiveRead();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Backup task submitted. Check Tasks and load the storage archive list after completion.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted || !_currentSession) return;
      final message = error is PveFailure
          ? error.message
          : 'Could not submit backup.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && _currentSession) setState(() => submitting = false);
    }
  }

  List<RecentServerTask> _backupTasks(Guest? guest) {
    if (guest == null || !_currentSession) return const <RecentServerTask>[];
    final matchesInInventory = widget.controller.inventory?.guests
        .where((row) => row.vmid == guest.vmid)
        .take(2);
    if (matchesInInventory?.length != 1) return const <RecentServerTask>[];
    final vmid = guest.vmid.toString();
    final matches = widget.controller.serverTasks
        .where(
          (task) =>
              task.operation.toLowerCase() == 'vzdump' &&
              task.node == guest.node &&
              task.resourceId == vmid,
        )
        .toList(growable: false);
    matches.sort((a, b) {
      final aTime =
          a.endedAt ??
          a.startedAt ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      final bTime =
          b.endedAt ??
          b.startedAt ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      return bTime.compareTo(aTime);
    });
    return matches.take(8).toList(growable: false);
  }

  String _snapshotSubtitle(GuestSnapshot snapshot) {
    final lines = <String>[];
    if (snapshot.isCurrent) {
      lines.add('Current configuration reported by Proxmox.');
    } else if (snapshot.createdAt != null) {
      lines.add('Created ${formatAge(snapshot.createdAt!)}');
    } else {
      lines.add('Creation time unavailable');
    }
    if (snapshot.parent != null) lines.add('Parent: ${snapshot.parent}');
    if (snapshot.includesMemory == true) lines.add('Includes VM memory state');
    if (snapshot.snapstate != null) {
      lines.add('Pending Proxmox state: ${snapshot.snapstate}');
    }
    if (snapshot.description != null) lines.add(snapshot.description!);
    return lines.join('\n');
  }

  String _backupTaskSubtitle(RecentServerTask task) {
    final when = task.endedAt ?? task.startedAt;
    final parts = <String>[task.node];
    if (when != null) parts.add(formatAge(when));
    if (task.exitStatus != null && task.exitStatus!.trim().isNotEmpty) {
      parts.add('Exit: ${task.exitStatus}');
    }
    return parts.join(' • ');
  }

  String _backupArchiveSubtitle(GuestBackupArchive archive) {
    final parts = <String>[archive.storage];
    if (canReportRestoreTest(archive)) {
      parts.add('Created ${formatAge(archive.createdAt!)}');
    } else {
      parts.add('Creation time unavailable');
    }
    if (archive.sizeBytes != null) {
      parts.add(formatBytes(archive.sizeBytes));
    }
    if (archive.format != null) {
      parts.add(archive.format!);
    }
    if (archive.protected == true) {
      parts.add('Protected flag reported by PVE');
    }
    return parts.join(' • ');
  }

  String _backupValidationArchiveText(
    GuestBackupValidationAssessment assessment, {
    required String? selectedStorage,
    required GuestBackupArchiveInventory? listing,
  }) {
    final lines = [
      if (selectedStorage != null)
        'Selected storage: $selectedStorage'
      else
        'No backup storage selected.',
    ];
    if (loadingBackupArchives) {
      lines.add('Previous archive evidence is hidden while checking.');
      return lines.join('\n');
    }
    if (listing == null) {
      lines.add(
        selectedStorage == null
            ? 'Not loaded. Open Backups to choose a storage and load archives.'
            : 'Not loaded. Open Backups to load archives for this storage.',
      );
      return lines.join('\n');
    }
    if (backupArchivesLoadedAt case final observed?) {
      lines.add('Archive list checked: ${archiveTimestamp(observed)}');
    }

    final archive = assessment.latestArchive;
    if (archive == null) {
      lines.add(
        listing.incomplete
            ? 'Archive list incomplete. A matching backup may have been omitted.'
            : 'No matching backup archive is currently visible.',
      );
    } else {
      lines.add(
        [
          '${assessment.visibleArchiveCount} matching archive'
              '${assessment.visibleArchiveCount == 1 ? '' : 's'} visible',
          'exact ${archive.kind.toUpperCase()} ${archive.vmid} identity',
          if (archive.createdAt case final created?)
            canReportRestoreTest(archive)
                ? 'latest visible created ${archiveTimestamp(created)} (${formatAge(created)})'
                : 'creation time unreliable',
          if (archive.sizeBytes != null) formatBytes(archive.sizeBytes),
        ].join(' • '),
      );
      if (listing.incomplete) {
        lines.add('Additional matching archives may have been omitted.');
      }
    }
    final ignored = listing.ignoredRecords;
    if (ignored > 0) {
      lines.add(
        '$ignored unusable archive ${ignored == 1 ? 'row' : 'rows'} ignored.',
      );
    }
    if (listing.scanLimited) {
      lines.add('Response exceeded the local archive scan limit.');
    } else if (listing.truncated) {
      lines.add('Response was truncated locally.');
    }
    return lines.join('\n');
  }

  String _backupValidationTaskText(GuestBackupValidationAssessment assessment) {
    final task = assessment.latestBackupTask;
    if (task == null) {
      return 'No matching task for this node and VMID in recent history.';
    }
    final when = task.endedAt ?? task.startedAt;
    final state = switch (assessment.taskEvidence) {
      BackupTaskEvidence.none => 'not visible',
      BackupTaskEvidence.running => 'running',
      BackupTaskEvidence.succeeded => 'succeeded',
      BackupTaskEvidence.failed => 'failed',
      BackupTaskEvidence.unknown => 'unknown',
    };
    return when == null
        ? 'Latest visible task: $state.'
        : 'Latest visible task: $state • ${formatAge(when)}.';
  }

  ForegroundReadSession? get _powerAuthorization {
    final scope = widget.controller.taskInspectionSession;
    return scope != null &&
            scope.connection.profileId == widget.profileId &&
            scope.connection.generation == widget.generation
        ? scope
        : null;
  }

  void _observePowerHold() {
    final attempt = _powerAttempt;
    if (attempt == null) return;
    final target = attempt.target.resolve(widget.controller.inventory);
    if (attempt.scope != _powerAuthorization || target == null) {
      _powerAttempt = null;
    } else if (widget.controller.isGuestActionBlocked(target)) {
      attempt.observedHold = true;
    } else if (attempt.observedHold) {
      // A later unrelated operation on the same VMID cannot revive this one.
      _powerAttempt = null;
    }
  }

  Future<void> execute(Guest guest, GuestAction action) async {
    if (!mounted || submitting || !_currentSession) return;
    final pageRoute = ModalRoute.of(context);
    if (pageRoute?.isCurrent != true) return;
    final controller = widget.controller;
    final profileId = widget.profileId;
    final generation = widget.generation;
    final connection = controller.active;
    final observation = controller.inventory;
    final authorization = _powerAuthorization;
    final targetRevision = _powerTargetRevision;
    bool exactTarget(Guest? target) =>
        target != null &&
        target.node == guest.node &&
        target.kind == guest.kind &&
        target.vmid == guest.vmid;
    if (authorization == null || !exactTarget(widget.guest)) return;
    bool sameConnection() =>
        mounted &&
        identical(widget.controller, controller) &&
        widget.profileId == profileId &&
        widget.generation == generation &&
        _currentSession &&
        controller.active?.endpoint == connection?.endpoint &&
        controller.active?.allowInvalidCertificates ==
            connection?.allowInvalidCertificates &&
        _powerAuthorization == authorization;
    bool sameReviewTarget() =>
        sameConnection() &&
        targetRevision == _powerTargetRevision &&
        exactTarget(widget.guest);
    bool ownsPage() => sameReviewTarget() && pageRoute?.isCurrent == true;

    final isForce = action == GuestAction.stop;
    final tlsWarning =
        widget.controller.active?.allowInvalidCertificates == true
        ? '\n\nINSECURE: server certificate verification is disabled.'
        : '';
    final target =
        'Target: ${widget.controller.active?.name ?? 'Unknown connection'} / '
        '${guest.node} / ${guest.kind.toUpperCase()} ${guest.vmid}.';
    var invalidated = false;
    var explicitlyApproved = false;
    String? confirmationBlock() {
      if (!sameReviewTarget()) {
        return 'Connection or guest changed. Reopen the guest.';
      }
      if (submitting) return 'Another action is being submitted.';
      final current = currentGuest();
      final guard = _guardReason(
        current,
        current != null && widget.controller.isGuestActionBlocked(current),
      );
      if (guard != null) return guard;
      if (invalidated ||
          observation == null ||
          !identical(controller.inventory, observation) ||
          !identical(current, guest) ||
          !action.allowedFor(guest)) {
        return 'Guest or inventory changed. Cancel and review the action again.';
      }
      return null;
    }

    void finishReview(BuildContext dialogContext, bool approve) {
      if (!dialogContext.mounted ||
          ModalRoute.of(dialogContext)?.isCurrent != true) {
        return;
      }
      if (approve) {
        if (confirmationBlock() != null) {
          invalidated = true;
          return;
        }
        explicitlyApproved = true;
      }
      Navigator.of(dialogContext).pop(approve);
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          if (!sameReviewTarget()) {
            invalidated = true;
            return AlertDialog(
              title: const Text('Connection changed'),
              content: const Text(
                'Guest details are no longer current. Reopen this guest '
                'from the active connection.',
              ),
              actions: [
                TextButton(
                  onPressed: () => finishReview(dialogContext, false),
                  child: const Text('Dismiss'),
                ),
              ],
            );
          }
          final blocked = confirmationBlock();
          if (blocked != null) invalidated = true;
          return AlertDialog(
            title: Text('${action.label} ${guest.name}?'),
            content: SingleChildScrollView(
              child: Text(
                (isForce
                        ? '$target\n\nForce stop immediately terminates this guest '
                              'without a graceful shutdown and can cause data loss. '
                              'Check the connection, node, VMID, and running services.'
                        : '$target\n\nProxmox will run this operation asynchronously.') +
                    tlsWarning +
                    (blocked == null ? '' : '\n\n$blocked'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => finishReview(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: blocked == null
                    ? () => finishReview(dialogContext, true)
                    : null,
                child: Text(isForce ? 'Force stop' : 'Confirm'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true ||
        !explicitlyApproved ||
        !ownsPage() ||
        confirmationBlock() != null) {
      return;
    }
    final attempt = _PagePowerAttempt(
      authorization,
      GuestPowerFollowupTarget.fromGuest(guest),
      action,
    );
    setState(() {
      submitting = true;
      _powerAttempt = attempt;
    });
    void recordWorker(GuestPowerWorkerClue clue) {
      _observePowerHold();
      if (identical(_powerAttempt, attempt) && attempt.observedHold) {
        attempt.worker = clue;
      }
    }

    try {
      await controller.runAction(guest, action, profileId: profileId);
      if (mounted && ownsPage() && exactTarget(currentGuest())) {
        recordWorker(GuestPowerWorkerClue.referenceReturned);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Task submitted. Check Tasks for its final result.'),
          ),
        );
      }
    } catch (e) {
      if (mounted && ownsPage() && exactTarget(currentGuest())) {
        if (e is PveFailure && e.mayHaveExecuted) {
          recordWorker(GuestPowerWorkerClue.unconfirmed);
        }
        final msg = e is PveFailure ? e.message : 'Could not submit action.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(msg)));
      }
    } finally {
      if (mounted) {
        setState(() {
          if (identical(_powerAttempt, attempt) && attempt.worker == null) {
            _powerAttempt = null;
          }
          submitting = false;
        });
      }
    }
  }

  Future<void> _openTemplateClone(Guest source) async {
    if (!_currentSession || submitting) return;
    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TemplateClonePage(
          controller: widget.controller,
          source: source,
          profileId: widget.profileId,
          generation: widget.generation,
        ),
      ),
    );
    if (!mounted || !_currentSession || submitted != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Clone task submitted. Check Tasks for its final result.',
        ),
      ),
    );
  }

  List<Node> _migrationTargets(Guest guest) {
    final inv = widget.controller.inventory;
    if (inv == null) return const <Node>[];
    final targets =
        inv.nodes
            .where((node) => node.name != guest.node && node.status == 'online')
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return targets;
  }

  Future<void> _openMigration(Guest source) async {
    if (!_currentSession || submitting) return;
    final versionBlocker = GuestMigrationPreflight.versionBlocker(
      source.kind,
      widget.controller.active?.lastServerVersion,
    );
    if (versionBlocker != null) {
      await _showGuestDialog<void>(
        builder: (dialogContext) => OperationReviewDialog(
          title: 'Checks unavailable',
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
          children: [
            Text(versionBlocker),
            const SizedBox(height: 12),
            _operationConnectionContext(),
          ],
        ),
      );
      return;
    }
    final reviewedInventory = widget.controller.inventory;
    final targets = _migrationTargets(source);
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No other online destination node is available.'),
        ),
      );
      return;
    }

    var destinationExpired = false;
    final target = await _showGuestDialog<String>(
      barrierDismissible: true,
      builder: (dialogContext) {
        if (destinationExpired ||
            !identical(widget.controller.inventory, reviewedInventory) ||
            !widget.controller.isInventoryWriteSafe ||
            widget.controller.refreshing) {
          destinationExpired = true;
          return const OperationReviewExpired(
            reason: 'Inventory changed. Choose a destination again.',
          );
        }
        return SimpleDialog(
          title: const Text('Choose destination node'),
          children: [
            for (final node in targets)
              SimpleDialogOption(
                key: Key('guest-migration-target-${node.name}'),
                onPressed: () => Navigator.of(dialogContext).pop(node.name),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.dns_rounded),
                  title: Text(node.name),
                  subtitle: const Text('Online'),
                ),
              ),
          ],
        );
      },
    );
    if (!mounted || !_currentSession || target == null) return;

    GuestMigrationScope? currentScope() =>
        widget.controller.guestMigrationScope(
          guest: source,
          targetNode: target,
          profileId: widget.profileId,
          generation: widget.generation,
        );
    final review = currentScope();
    String? confirmationBlock() {
      final current = currentGuest();
      final guard = _guardReason(
        current,
        current != null && widget.controller.isGuestActionBlocked(current),
      );
      if (guard != null) return guard;
      if (review == null ||
          !identical(widget.controller.inventory, reviewedInventory) ||
          !identical(current, source) ||
          currentScope() != review) {
        return 'Migration checks are no longer current. Refresh and choose a destination again.';
      }
      return null;
    }

    FocusScope.of(context).unfocus();
    final confirmed = await _showGuestDialog<bool>(
      builder: (_) => review == null
          ? const OperationReviewExpired(
              reason:
                  'Cannot verify this guest and destination. Refresh and try again.',
            )
          : GuestMigrationDialog(
              controller: widget.controller,
              scope: review,
              blockedReason: confirmationBlock,
              connection: _operationConnectionContext(),
            ),
    );
    if (!mounted ||
        !_currentSession ||
        confirmed != true ||
        confirmationBlock() != null) {
      return;
    }

    setState(() => submitting = true);
    try {
      await widget.controller.runGuestMigration(
        source,
        GuestMigrationRequest(targetNode: target),
        profileId: widget.profileId,
        generation: widget.generation,
      );
      if (!mounted || !_currentSession) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Migration task submitted. Check Tasks for its final result.',
          ),
        ),
      );
    } catch (error) {
      if (mounted && _currentSession) {
        final message = error is PveFailure
            ? error.message
            : 'Could not submit migration.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  Future<void> _openDeletion(Guest source) async {
    if (!_currentSession ||
        submitting ||
        !source.isStopped ||
        source.isTemplate) {
      return;
    }
    final expected = 'DELETE ${source.name} ${source.vmid}';
    var confirmation = '';
    var backupAcknowledged = false;
    var invalidated = false;
    String? confirmationBlock() {
      final current = currentGuest();
      final guard = _guardReason(
        current,
        current != null && widget.controller.isGuestActionBlocked(current),
      );
      if (guard != null) return guard;
      if (invalidated || !identical(current, source)) {
        return 'Guest or inventory changed. Cancel and review deletion again.';
      }
      return null;
    }

    final confirmed = await _showGuestDialog<bool>(
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final matches = confirmation.trim() == expected;
          final blocked = confirmationBlock();
          if (blocked != null) {
            invalidated = true;
            return AlertDialog(
              title: const Text('Deletion confirmation expired'),
              content: Text(blocked),
              scrollable: true,
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancel'),
                ),
              ],
            );
          }
          return AlertDialog(
            title: Text('Permanently delete ${source.name}?'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${source.kind.toUpperCase()} • ${source.node} • VMID ${source.vmid}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  'This permanently destroys the guest and the used/owned volumes Proxmox associates with it. '
                  'Snapshots are not backups. VirtHelm does not expose skip-lock, purge, or unreferenced-disk deletion options in this guarded slice.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 12),
                _operationConnectionContext(),
                const Text(
                  'The guest must remain stopped. The exact guest identity, clean inventory, and VM.Allocate privilege are revalidated immediately before exactly one DELETE request. VirtHelm never retries a deletion mutation automatically.',
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  key: const Key('guest-delete-backup-ack'),
                  contentPadding: EdgeInsets.zero,
                  value: backupAcknowledged,
                  onChanged: (value) =>
                      setDialogState(() => backupAcknowledged = value ?? false),
                  title: const Text(
                    'I verified any required recoverable backup outside this confirmation.',
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
                const SizedBox(height: 8),
                Text(
                  'Type exactly: $expected',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('guest-delete-confirmation'),
                  initialValue: confirmation,
                  decoration: const InputDecoration(
                    labelText: 'Destructive confirmation',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) =>
                      setDialogState(() => confirmation = value),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('guest-delete-submit'),
                onPressed: matches && backupAcknowledged
                    ? () {
                        if (confirmationBlock() == null) {
                          Navigator.of(dialogContext).pop(true);
                        }
                      }
                    : null,
                child: const Text('Delete permanently'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted ||
        !_currentSession ||
        confirmed != true ||
        confirmationBlock() != null) {
      return;
    }

    setState(() => submitting = true);
    try {
      await widget.controller.runGuestDeletion(
        source,
        profileId: widget.profileId,
        generation: widget.generation,
      );
      if (!mounted || !_currentSession) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Deletion task submitted. Check Tasks for its final result.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        final message = error is PveFailure
            ? error.message
            : 'Could not submit deletion.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  GuestAction _primaryAction(Guest? guest) {
    if (guest == null) return GuestAction.start;
    return guest.isStopped ? GuestAction.start : GuestAction.shutdown;
  }

  IconData _actionIcon(GuestAction action) => switch (action) {
    GuestAction.start => Icons.play_arrow_rounded,
    GuestAction.shutdown => Icons.power_settings_new_rounded,
    GuestAction.reboot => Icons.restart_alt_rounded,
    GuestAction.stop => Icons.warning_amber_rounded,
  };

  static const _templatePowerNote =
      'Template power actions are unavailable. Use the reviewed clone wizard for a full same-node clone.';

  String get _inventoryWriteWarning =>
      widget.controller.inventoryWarning ??
      'Inventory verification is incomplete — actions disabled.';

  // The footer uses the write blocker even for templates; the explanatory
  // clone note must not mask stale inventory or an in-flight operation.
  String? _writeBlockReason(Guest? guest, bool operationBlocked) {
    if (guest == null) {
      return 'Guest is not present in the current inventory.';
    }
    if (operationBlocked) {
      return 'Operation pending or outcome uncertain. Check Tasks.';
    }
    if (!widget.controller.isInventoryFresh) {
      return widget.controller.isDeviceOffline
          ? 'No default network — actions are disabled.'
          : 'A fresh inventory is required — actions are disabled.';
    }
    if (!widget.controller.isInventoryWriteSafe) return _inventoryWriteWarning;
    if (widget.controller.refreshing) {
      return 'Refreshing inventory — actions are temporarily disabled.';
    }
    return null;
  }

  String? _guardReason(Guest? guest, bool operationBlocked) =>
      guest?.isTemplate == true
      ? _templatePowerNote
      : _writeBlockReason(guest, operationBlocked);

  Widget _tabList({required Key key, required List<Widget> children}) =>
      RefreshIndicator(
        onRefresh: widget.controller.refresh,
        child: ListView(
          key: key,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 30),
          children: children,
        ),
      );

  Widget _identityHeader(Guest? guest, {required bool lastObserved}) {
    final theme = Theme.of(context);
    return GuestDetailSection(
      key: const Key('guest-overview-identity'),
      child: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                guest?.name ?? widget.guest.name,
                style: theme.textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${widget.guest.kind.toUpperCase()} • VMID ${widget.guest.vmid}'
                  '${guest?.isTemplate == true ? ' • Template' : ''}'
                  '\nNode: ${widget.guest.node}',
                  style: theme.textTheme.bodySmall,
                ),
                StatusChip(
                  status: guest?.status ?? 'unavailable',
                  lastObserved: guest != null && lastObserved,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _overviewTab(Guest? guest, {required String? guardReason}) {
    final controller = widget.controller;
    final inventory = controller.inventory;
    final refreshing = controller.refreshing;
    final current = controller.isInventoryFresh && !refreshing;
    final attempt = _powerAttempt;
    final showPowerFollowup =
        attempt != null &&
        attempt.worker != null &&
        attempt.scope == _powerAuthorization &&
        guest != null &&
        identical(attempt.target.resolve(inventory), guest) &&
        controller.isGuestActionBlocked(guest);
    final partial = (inventory?.malformedGuestRecords ?? 0) > 0;
    final observation = refreshing
        ? 'Refreshing inventory'
        : inventory == null
        ? 'No inventory loaded'
        : !current
        ? 'Last observed inventory'
        : partial
        ? 'Partial live inventory'
        : 'Live inventory';
    final detail = [
      if (inventory != null)
        '${current ? 'Updated' : 'Observed'} ${formatAge(inventory.fetchedAt)}.',
      if (partial && !current) 'The displayed inventory is partial.',
      if (guest == null)
        'Utilization is unavailable because this guest is not visible on its original node.'
      else if (!current)
        'These are previous readings.',
      if (partial && current && guardReason != _inventoryWriteWarning)
        _inventoryWriteWarning,
    ].join(' ');
    return _tabList(
      key: const Key('guest-overview-list'),
      children: [
        _identityHeader(guest, lastObserved: !current),
        if (showPowerFollowup) ...[
          const SizedBox(height: 8),
          GuestPowerFollowupPanel(
            key: const Key('guest-power-followup'),
            action: attempt.action,
            worker: attempt.worker!,
            guest: guest,
            inventoryCurrent:
                current && attempt.target.hasOneOnlineNode(inventory),
          ),
        ],
        const SizedBox(height: 8),
        MessageCard(
          key: const Key('guest-overview-observation'),
          title: observation,
          text: detail,
          icon: refreshing
              ? Icons.sync_rounded
              : current
              ? Icons.monitor_heart_outlined
              : Icons.history_rounded,
          tone: partial || (!current && !refreshing)
              ? MessageTone.warning
              : MessageTone.neutral,
        ),
        if (guest != null)
          GuestPowerTimelineEntry(app: controller, guest: guest),
        if (guest != null && !guest.isTemplate) ...[
          const SizedBox(height: 10),
          _guestNetworkEntry(guest),
        ],
        if (guest != null) ...[
          const SizedBox(height: 20),
          SectionHeading(
            title: !current
                ? 'Last observed utilization'
                : partial
                ? 'Reported utilization'
                : 'Live utilization',
          ),
          const SizedBox(height: 10),
          MetricBar(
            label: 'CPU',
            value: formatPercent(guest.cpu),
            fraction: guest.cpu,
            icon: Icons.memory_rounded,
          ),
          const SizedBox(height: 8),
          MetricBar(
            label: 'Memory',
            value: '${formatBytes(guest.mem)} / ${formatBytes(guest.maxMem)}',
            fraction:
                guest.maxMem != null && guest.maxMem! > 0 && guest.mem != null
                ? guest.mem! / guest.maxMem!
                : null,
            icon: Icons.storage_rounded,
          ),
          const SizedBox(height: 8),
          GuestDetailSection(
            child: Column(
              children: [
                ListTile(
                  title: const Text('Disk usage'),
                  subtitle: Text(
                    '${formatBytes(guest.disk)} / ${formatBytes(guest.maxDisk)}',
                  ),
                  leading: const Icon(Icons.disc_full_outlined),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                ListTile(
                  title: const Text('Uptime'),
                  subtitle: Text(formatUptime(guest.uptime)),
                  leading: const Icon(Icons.schedule_rounded),
                ),
              ],
            ),
          ),
          if (guest.pool != null || guest.tags.isNotEmpty) ...[
            const SizedBox(height: 20),
            const SectionHeading(title: 'Organization'),
            const SizedBox(height: 10),
            GuestDetailSection(
              child: Column(
                children: [
                  if (guest.pool != null)
                    ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: const Text('Pool'),
                      subtitle: Text(guest.pool!),
                    ),
                  if (guest.pool != null && guest.tags.isNotEmpty)
                    const Divider(height: 1, indent: 16, endIndent: 16),
                  if (guest.tags.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.sell_outlined),
                      title: const Text('Tags'),
                      subtitle: Text(guest.tags.join(', ')),
                    ),
                ],
              ),
            ),
          ],
          if (guest.kind == 'qemu' && !guest.isTemplate) ...[
            const SizedBox(height: 12),
            _guestFilesystemsEntry(guest),
            _guestOsEntry(guest),
          ],
        ],
      ],
    );
  }

  Widget _guestNetworkEntry(Guest guest) {
    final controller = widget.controller;
    GuestNetworkScope? current() => controller.guestNetworkScope(
      profileId: widget.profileId,
      generation: widget.generation,
      guest: guest,
    );
    final supported = supportsGuestNetworkVersion(
      controller.active?.lastServerVersion,
    );
    final isLxc = guest.kind == 'lxc';
    final ready = current() != null;
    return GuestDetailSection(
      child: ListTile(
        key: const Key('open-guest-network'),
        leading: const Icon(Icons.hub_outlined),
        title: const Text('Guest IP addresses'),
        subtitle: Text(
          !supported
              ? 'Preview: PVE 8.4 or 9.2'
              : !guest.isRunning
              ? (isLxc ? 'Container must be running' : 'VM must be running')
              : !ready
              ? 'Current guest inventory required'
              : isLxc
              ? 'Read from Proxmox container interfaces'
              : 'Read from the QEMU guest agent',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: !ready
            ? null
            : () {
                final scope = current();
                if (scope == null) return;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GuestNetworkPage(
                      controller: controller,
                      initialScope: scope,
                    ),
                  ),
                );
              },
      ),
    );
  }

  Widget _guestFilesystemsEntry(Guest guest) {
    final controller = widget.controller;
    if (!supportsGuestNetworkVersion(controller.active?.lastServerVersion)) {
      return const SizedBox.shrink();
    }
    GuestConfigObservation? current() => controller.guestFilesystemScope(
      profileId: widget.profileId,
      generation: widget.generation,
      guest: guest,
    );
    return GuestDetailSection(
      child: ListTile(
        key: const Key('open-guest-filesystems'),
        leading: const Icon(Icons.folder_outlined),
        title: const Text('Guest filesystems'),
        subtitle: Text(
          !guest.isRunning
              ? 'VM must be running'
              : 'Reported by the guest agent',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: current() == null
            ? null
            : () {
                final scope = current();
                if (scope == null) return;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GuestFilesystemsPage(
                      controller: controller,
                      initialScope: scope,
                    ),
                  ),
                );
              },
      ),
    );
  }

  Widget _guestOsEntry(Guest guest) {
    final controller = widget.controller;
    if (!supportsGuestNetworkVersion(controller.active?.lastServerVersion)) {
      return const SizedBox.shrink();
    }
    GuestConfigObservation? current() => controller.guestOsScope(
      profileId: widget.profileId,
      generation: widget.generation,
      guest: guest,
    );
    return GuestDetailSection(
      child: ListTile(
        key: const Key('open-guest-os'),
        leading: const Icon(Icons.computer_outlined),
        title: const Text('Guest OS'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: current() == null
            ? null
            : () {
                final scope = current();
                if (scope == null) return;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GuestOsPage(
                      controller: controller,
                      initialScope: scope,
                    ),
                  ),
                );
              },
      ),
    );
  }

  Widget _metricsTab(Guest? guest) {
    final session = _currentHistorySession;
    final series = guest != null && _hasHistorySession ? metricSeries : null;
    final epoch = _historyEpoch;
    final tableScope = (
      changes: widget.controller,
      isCurrent: () =>
          mounted &&
          _historyEpoch == epoch &&
          _hasHistorySession &&
          identical(metricSeries, series),
    );
    final points = series?.points ?? const <GuestMetricPoint>[];
    final cpuPoints = points
        .where((point) => point.cpuFraction != null)
        .toList(growable: false);
    final memoryPoints = points
        .where((point) => point.memoryFraction != null)
        .toList(growable: false);
    final cpuHistory = normalizedSamples(
      cpuPoints.map((point) => point.cpuFraction),
    );
    final memoryHistory = normalizedSamples(
      memoryPoints.map((point) => point.memoryFraction),
    );
    return _tabList(
      key: const Key('guest-metrics-list'),
      children: [
        Text(
          'Performance history',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          'Read-only Proxmox RRD averages loaded only when requested. '
          'History stays in this screen and is not cached.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final timeframe in GuestMetricTimeframe.values)
              ChoiceChip(
                label: Text(timeframe.label),
                selected: metricTimeframe == timeframe,
                onSelected: guest == null || loadingMetrics || comparisonLoading
                    ? null
                    : (_) => selectMetricTimeframe(timeframe),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed:
                guest == null ||
                    session == null ||
                    loadingMetrics ||
                    comparisonLoading
                ? null
                : loadMetrics,
            icon: loadingMetrics
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.show_chart_rounded),
            label: Text(
              loadingMetrics
                  ? 'Loading history…'
                  : series == null
                  ? 'Load history'
                  : 'Refresh history',
            ),
          ),
        ),
        if (guest == null) ...[
          const SizedBox(height: 10),
          const MessageCard(
            title: 'History unavailable',
            text: 'This guest is not visible in the current inventory.',
          ),
        ],
        if (guest != null && session == null) ...[
          const SizedBox(height: 10),
          const Text('Reconnect or refresh the overview to load history.'),
        ],
        if (guest != null && _hasHistorySession && metricError != null) ...[
          const SizedBox(height: 10),
          Text(
            metricError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (series != null) ...[
          const SizedBox(height: 10),
          MessageCard(
            key: const Key('guest-metrics-coverage'),
            title: loadingMetrics
                ? 'Previous history read'
                : '${metricTimeframe.label} history',
            text: [
              '${points.length} usable samples',
              if (series.malformedRecords > 0)
                '${series.malformedRecords} malformed ignored',
              if (series.truncated) 'Response truncated locally',
              if (_metricsLoadedAt != null)
                'Loaded ${formatAge(_metricsLoadedAt!)}',
            ].join('\n'),
            icon: Icons.query_stats_outlined,
          ),
          if (_comparisonPeers().isNotEmpty || comparisonPeer != null) ...[
            const SizedBox(height: 8),
            _comparisonCard(series),
          ],
          const SizedBox(height: 8),
          SparklineCard(
            title: 'CPU average',
            icon: Icons.memory_rounded,
            values: cpuHistory,
            timestamps: cpuPoints.map((point) => point.timestamp).toList(),
            summary: fractionRangeSummary(cpuHistory),
            axisLabel: 'CPU usage (%)',
            tableScope: tableScope,
            secondaryText:
                '${cpuPoints.length} of ${points.length} usable timestamps report CPU',
            timeframeLabel: metricTimeframe.label,
          ),
          const SizedBox(height: 8),
          SparklineCard(
            title: 'Memory average',
            icon: Icons.storage_rounded,
            values: memoryHistory,
            timestamps: memoryPoints.map((point) => point.timestamp).toList(),
            summary: fractionRangeSummary(memoryHistory),
            axisLabel: 'Memory usage (%)',
            tableScope: tableScope,
            secondaryText:
                '${memoryPoints.length} of ${points.length} usable timestamps report memory',
            timeframeLabel: metricTimeframe.label,
          ),
        ],
      ],
    );
  }

  Widget _configurationSection(
    String title,
    IconData icon,
    List<GuestConfigurationField> fields,
  ) => GuestDetailSection(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final field in fields)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    field.label,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(field.value),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  static const _permissionGroups = [
    (
      'Guest operations',
      [
        ('VM.Audit', 'Inspect guest', Icons.visibility_outlined),
        ('VM.PowerMgmt', 'Power controls', Icons.power_settings_new_rounded),
        ('VM.Backup', 'Guest backup', Icons.backup_outlined),
        ('VM.Snapshot', 'Create / delete snapshots', Icons.camera_outlined),
        ('VM.Snapshot.Rollback', 'Rollback snapshots', Icons.restore_rounded),
        ('VM.Clone', 'Clone guest', Icons.copy_all_outlined),
        ('VM.Migrate', 'Migrate guest', Icons.drive_file_move_outline),
        (
          'VM.Allocate',
          'Delete guest / allocate VMID',
          Icons.delete_forever_outlined,
        ),
      ],
    ),
    (
      'Configuration privileges',
      [
        ('VM.Config.CPU', 'Configure CPU', Icons.memory_rounded),
        (
          'VM.Config.Memory',
          'Configure memory',
          Icons.developer_board_outlined,
        ),
        ('VM.Config.Disk', 'Configure disks', Icons.storage_rounded),
        ('VM.Config.Network', 'Configure network', Icons.hub_outlined),
        ('VM.Config.Options', 'Configure other options', Icons.tune_rounded),
      ],
    ),
  ];

  Widget _permissionTile({
    required GuestPermissionSnapshot snapshot,
    required String privilege,
    required String label,
    required IconData icon,
  }) {
    final reported = snapshot.has(privilege);
    final theme = Theme.of(context);
    final color = reported
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return GuestDetailSection(
      key: ValueKey('guest-permission-$privilege'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(privilege, style: theme.textTheme.bodySmall),
                        Text(
                          reported ? 'Reported' : 'Not reported',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: color,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _accessTab(Guest? guest) {
    final scope = _currentPermissionsScope(guest);
    final current = scope != null && scope == _permissions.scope;
    final visible = current ? _permissions.value : null;
    final theme = Theme.of(context);
    final reported = visible == null
        ? 0
        : _permissionGroups
              .expand((group) => group.$2)
              .where((entry) => visible.has(entry.$1))
              .length;
    final otherCount = (visible?.privileges.length ?? 0) - reported;
    final partial =
        visible != null &&
        (visible.truncated || visible.malformedPrivileges > 0);
    final groups = [
      if (visible != null)
        for (final (label, entries) in _permissionGroups)
          (
            label,
            entries
                .where(
                  (entry) => !_reportedPermissionsOnly || visible.has(entry.$1),
                )
                .toList(growable: false),
          ),
    ];

    return _tabList(
      key: const Key('guest-access-list'),
      children: [
        const SectionHeading(title: 'Guest access'),
        const SizedBox(height: 6),
        Text(
          guest == null
              ? 'Permission hints are unavailable because this guest is not visible in inventory.'
              : 'Shows the active token’s privileges on /vms/${guest.vmid}. '
                    'These are capability hints only. Proxmox still decides whether to allow each operation.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            key: const Key('guest-load-permissions'),
            onPressed: scope == null || _permissions.loading
                ? null
                : loadPermissions,
            icon: _permissions.loading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.admin_panel_settings_outlined),
            label: Text(
              _permissions.loading
                  ? 'Loading permission hints…'
                  : visible == null
                  ? 'Load permission hints'
                  : 'Refresh permission hints',
            ),
          ),
        ),
        if (guest != null && scope == null) ...[
          const SizedBox(height: 8),
          const MessageCard(
            text:
                'Permission hints require a current connection and guest inventory.',
          ),
        ],
        if (current && _permissions.error != null) ...[
          const SizedBox(height: 10),
          MessageCard(text: _permissions.error!, tone: MessageTone.error),
        ],
        if (visible != null) ...[
          const SizedBox(height: 10),
          MessageCard(
            key: const Key('guest-access-coverage'),
            title: partial ? 'Partial permission report' : 'Permission report',
            text: [
              'Reviewed privileges reported: $reported',
              if (otherCount > 0) 'Other privileges not shown: $otherCount',
              if (visible.malformedPrivileges > 0)
                '${visible.malformedPrivileges} malformed ignored',
              if (visible.truncated) 'Privilege list truncated locally',
              if (_permissions.loadedAt != null)
                '${_permissions.loading ? 'Previous read' : 'Loaded'} ${formatAge(_permissions.loadedAt!)}',
            ].join('\n'),
            icon: Icons.fact_check_outlined,
            tone: partial ? MessageTone.warning : MessageTone.neutral,
          ),
          const SizedBox(height: 8),
          Text(
            'Reported privileges do not enable configuration editing or restore. '
            'Other checks and permissions may still be required.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              key: const Key('guest-permissions-reported-only'),
              label: const Text('Reported only'),
              selected: _reportedPermissionsOnly,
              onSelected: (value) =>
                  setState(() => _reportedPermissionsOnly = value),
            ),
          ),
          if (_reportedPermissionsOnly && reported == 0) ...[
            const SizedBox(height: 8),
            const MessageCard(
              title: 'No reviewed privileges reported',
              text: 'Clear the filter to see the full list VirtHelm checks.',
            ),
          ],
          for (final (title, entries) in groups)
            if (entries.isNotEmpty) ...[
              const SizedBox(height: 14),
              SectionHeading(title: title),
              const SizedBox(height: 8),
              for (final (privilege, label, icon) in entries) ...[
                _permissionTile(
                  snapshot: visible,
                  privilege: privilege,
                  label: label,
                  icon: icon,
                ),
                const SizedBox(height: 6),
              ],
            ],
        ],
      ],
    );
  }

  Widget _guestNotesEntry(Guest guest) {
    final controller = widget.controller;
    GuestNotesScope? current() => controller.guestNotesScope(
      profileId: widget.profileId,
      generation: widget.generation,
      guest: guest,
    );
    final ready = current() != null;
    return GuestDetailSection(
      child: ListTile(
        key: const Key('open-guest-notes'),
        leading: const Icon(Icons.notes_outlined),
        title: const Text('Guest notes'),
        subtitle: Text(
          ready
              ? 'Read from Proxmox · not saved'
              : 'Requires a current guest on PVE 8.4 or 9.2',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: ready
            ? () {
                final scope = current();
                if (scope == null) return;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GuestNotesPage(
                      controller: controller,
                      initialScope: scope,
                    ),
                  ),
                );
              }
            : null,
      ),
    );
  }

  Widget? _guestFirewallEntry(Guest guest) {
    final controller = widget.controller;
    GuestFirewallScope? current() => controller.guestFirewallScope(
      profileId: widget.profileId,
      generation: widget.generation,
      guest: guest,
    );
    if (current() == null) return null;
    return GuestDetailSection(
      child: ListTile(
        key: const Key('open-guest-firewall'),
        leading: const Icon(Icons.shield_outlined),
        title: const Text('Firewall settings'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () {
          final scope = current();
          if (!mounted || scope == null) return;
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) =>
                  GuestFirewallPage(controller: controller, scope: scope),
            ),
          );
        },
      ),
    );
  }

  Widget _configurationTab(Guest? guest) {
    final scope = _currentConfigurationScope(guest);
    final current = scope != null && scope == _configuration.scope;
    final visibleConfiguration = current ? _configuration.value : null;
    final theme = Theme.of(context);
    final query = _configurationSearch.text.trim().toLowerCase();
    final filterActive = query.isNotEmpty;
    List<GuestConfigurationField> matching(
      List<GuestConfigurationField> fields,
    ) {
      if (!filterActive) return fields;
      return fields
          .where(
            (field) =>
                field.label.toLowerCase().contains(query) ||
                field.key.toLowerCase().contains(query) ||
                field.value.toLowerCase().contains(query),
          )
          .toList(growable: false);
    }

    final sections = [
      if (visibleConfiguration != null) ...[
        (
          'Compute',
          Icons.memory_rounded,
          matching(visibleConfiguration.compute),
        ),
        (
          'Platform & boot',
          Icons.settings_suggest_outlined,
          matching(visibleConfiguration.platform),
        ),
        (
          'Storage',
          Icons.storage_rounded,
          matching(visibleConfiguration.storage),
        ),
        ('Network', Icons.hub_outlined, matching(visibleConfiguration.network)),
      ],
    ];
    final matchCount = sections.fold(
      0,
      (count, section) => count + section.$3.length,
    );
    return _tabList(
      key: const Key('guest-configuration-list'),
      children: [
        const SectionHeading(title: 'Guest configuration'),
        const SizedBox(height: 6),
        Text(
          'Read-only. VirtHelm shows only reviewed allowlisted fields and never '
          'saves them on this device.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        GuestStorageConfigurationControls(
          app: widget.controller,
          guest: guest,
          currentScope: () =>
              mounted ? _currentConfigurationScope(currentGuest()) : null,
          loading: _configuration.loading,
          previouslyLoaded: visibleConfiguration != null,
          load: loadConfiguration,
          accepted: () {
            if (!mounted ||
                _configuration.loading ||
                _configuration.error != null) {
              return null;
            }
            final s = _configuration.scope,
                refs = _configuration.value?.storageReferences;
            if (s == null ||
                refs == null ||
                s != _currentConfigurationScope(currentGuest())) {
              return null;
            }
            return (
              scope: s,
              references: refs,
              sequence: _configuration.sequence,
            );
          },
        ),
        if (guest != null) ...[
          const SizedBox(height: 8),
          _guestNotesEntry(guest),
          ?_guestFirewallEntry(guest),
        ],
        if (guest != null && scope == null) ...[
          const SizedBox(height: 8),
          const MessageCard(
            text:
                'Configuration requires a current connection and guest inventory.',
          ),
        ],
        if (current && _configuration.error != null) ...[
          const SizedBox(height: 10),
          MessageCard(text: _configuration.error!, tone: MessageTone.error),
        ],
        if (visibleConfiguration != null) ...[
          const SizedBox(height: 10),
          MessageCard(
            key: const Key('guest-configuration-coverage'),
            title: _configuration.loadedAt == null
                ? 'Configuration snapshot'
                : '${_configuration.loading ? 'Previous read' : 'Loaded'} ${formatAge(_configuration.loadedAt!)}',
            text: [
              '${visibleConfiguration.visibleFieldCount} reviewed fields',
              if (visibleConfiguration.withheldFields > 0)
                '${visibleConfiguration.withheldFields} withheld/unsupported',
              if (visibleConfiguration.malformedFields > 0)
                '${visibleConfiguration.malformedFields} malformed ignored',
              if (visibleConfiguration.truncated)
                'Device lists truncated locally',
            ].join('\n'),
            icon: Icons.fact_check_outlined,
          ),
          if (visibleConfiguration.visibleFieldCount == 0) ...[
            const SizedBox(height: 8),
            const MessageCard(
              title: 'No reviewed fields available',
              text:
                  'The server did not return configuration fields approved for display.',
              icon: Icons.visibility_off_outlined,
            ),
          ] else ...[
            const SizedBox(height: 12),
            TextField(
              key: const Key('guest-configuration-search'),
              controller: _configurationSearch,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Find a field',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _configurationSearch.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear field search',
                        onPressed: () {
                          setState(_configurationSearch.clear);
                          FocusScope.of(context).unfocus();
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
            if (filterActive) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  matchCount == 0
                      ? 'No reviewed fields match'
                      : '$matchCount of ${visibleConfiguration.visibleFieldCount} reviewed fields',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
            for (final (title, icon, fields) in sections)
              if (fields.isNotEmpty) ...[
                const SizedBox(height: 8),
                _configurationSection(title, icon, fields),
              ],
          ],
        ],
        const SizedBox(height: 14),
        Text(
          'Configuration editing remains disabled.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _ioTab(Guest? guest) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final inventory = controller.inventory;
    final current = controller.isInventoryFresh && !controller.refreshing;
    Widget group(
      String title,
      IconData icon,
      List<(String, int?)> reads,
    ) => GuestDetailSection(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            for (final (label, bytes) in reads) ...[
              const Divider(height: 20),
              Text(
                '$label: ${bytes == null ? 'Not reported' : formatBytes(bytes)}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );

    return _tabList(
      key: const Key('guest-io-list'),
      children: [
        const SectionHeading(title: 'Guest I/O counters'),
        const SizedBox(height: 6),
        Text(
          'Cumulative byte totals, not live transfer rates. Counters may reset.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        if (guest == null)
          const MessageCard(
            title: 'Counters unavailable',
            text: 'This guest is not visible in the current inventory.',
          )
        else ...[
          MessageCard(
            key: const Key('guest-io-observation'),
            title: controller.refreshing
                ? 'Refreshing inventory'
                : !current
                ? 'Last observed counters'
                : inventory!.malformedGuestRecords > 0
                ? 'Counters from partial inventory'
                : 'Latest reported counters',
            text: 'Observed ${formatAge(inventory!.fetchedAt)}.',
            icon: current
                ? Icons.monitor_heart_outlined
                : Icons.history_rounded,
          ),
          const SizedBox(height: 8),
          group('Network traffic', Icons.swap_vert_rounded, [
            ('Received', guest.netIn),
            ('Sent', guest.netOut),
          ]),
          const SizedBox(height: 8),
          group('Disk I/O', Icons.storage_rounded, [
            ('Read', guest.diskRead),
            ('Written', guest.diskWrite),
          ]),
        ],
      ],
    );
  }

  bool _isRestoreHandoffScopeCurrent(
    GuestRestorePlanPreflight plan,
    GuestBackupArchive selected,
    GuestBackupArchiveInventory listing,
  ) {
    if (!mounted) return false;
    final guest = currentGuest();
    final observation = _restoreDestinationObservation;
    if (guest == null ||
        observation == null ||
        _recoverySection != _RecoverySection.backups ||
        loadingBackupArchives ||
        loadingRestorePlan ||
        !identical(restorePlan, plan) ||
        !identical(_restoreArchive, selected) ||
        _restoreDestinationExpiry() != null) {
      return false;
    }
    final archiveStorage = _effectiveBackupArchiveStorage(
      _backupStorageIds(guest),
    );
    if (archiveStorage != selected.storage ||
        !identical(_visibleBackupArchives(guest, archiveStorage), listing) ||
        !_restoreTargetStorageIds(guest).contains(plan.targetStorage)) {
      return false;
    }
    final claims = listing.archives
        .where((archive) => archive.volid == selected.volid)
        .take(2);
    if (claims.length != 1 || !identical(claims.single, selected)) return false;

    final source = plan.sourceArchive;
    final request = observation.request;
    return guest.node == selected.node &&
        guest.kind == selected.kind &&
        guest.vmid == selected.vmid &&
        source.volid == selected.volid &&
        source.storage == selected.storage &&
        source.node == selected.node &&
        source.kind == selected.kind &&
        source.vmid == selected.vmid &&
        (selected.createdAt == null ||
            source.createdAt?.millisecondsSinceEpoch ==
                selected.createdAt?.millisecondsSinceEpoch) &&
        observation.kind == source.kind &&
        request.targetNode == plan.targetNode &&
        request.targetVmid == plan.targetVmid &&
        request.targetStorage == plan.targetStorage;
  }

  void _openRestoreHandoff(
    RecoveryHandoff handoff,
    GuestRestorePlanPreflight plan,
    GuestBackupArchive selected,
    GuestBackupArchiveInventory listing,
  ) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final controller = widget.controller;
    bool current() =>
        mounted &&
        identical(widget.controller, controller) &&
        restorePlanLoadedAt?.isAtSameMomentAs(handoff.observedAt) == true &&
        _isRestoreHandoffScopeCurrent(plan, selected, listing);

    if (!current()) return;
    if (!handoff.canDisplayAt(DateTime.now())) {
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Handoff expired.')));
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => RestoreHandoffPage(
            handoff: handoff,
            changes: controller,
            isScopeCurrent: current,
          ),
        ),
      ),
    );
  }

  Future<void> _inspectSelectedArchiveConfiguration(
    GuestRestorePlanPreflight plan,
    GuestBackupArchive selected,
    GuestBackupArchiveInventory listing,
    TabController tabs,
  ) async {
    final route = ModalRoute.of(context);
    final controller = widget.controller;
    bool current() =>
        mounted &&
        route?.isCurrent == true &&
        tabs.index == _GuestSectionMenu.sections.length - 1 &&
        identical(widget.controller, controller) &&
        _isRestoreHandoffScopeCurrent(plan, selected, listing) &&
        controller.canInspectRestoreArchiveConfig(plan);
    if (_archiveConfigReview != null || !current()) return;
    final timeLeft = controller.restoreArchiveConfigRemaining(plan);
    if (timeLeft == null) {
      setState(() {});
      return;
    }

    final review = _GuestArchiveConfigReview();
    setState(() => _archiveConfigReview = review);
    void retire() {
      if (review.retired.isCompleted) return;
      review.close();
      if (mounted && identical(_archiveConfigReview, review)) setState(() {});
    }

    bool currentReview() =>
        identical(_archiveConfigReview, review) &&
        !review.retired.isCompleted &&
        current();
    void retireIfStale() {
      if (!currentReview()) retire();
    }

    void routeChanged(AnimationStatus _) => retireIfStale();

    final transition = route?.secondaryAnimation;
    transition?.addStatusListener(routeChanged);
    tabs.addListener(retireIfStale);
    controller.addListener(retireIfStale);
    final deadline = Timer(timeLeft, retire);
    review.detach = () {
      deadline.cancel();
      controller.removeListener(retireIfStale);
      tabs.removeListener(retireIfStale);
      transition?.removeStatusListener(routeChanged);
    };

    RestoreArchiveConfigEvidence? evidence;
    try {
      evidence = await controller.inspectRestoreArchiveConfig(
        plan,
        isReviewCurrent: currentReview,
        retired: review.retired.future,
      );
    } catch (_) {
      // The route never shows transport/body diagnostics or raw config values.
    }
    if (!currentReview()) {
      retire();
      return;
    }
    setState(() {
      review.loading = false;
      review.value = evidence;
    });
  }

  Widget _archiveConfigurationReview(
    GuestRestorePlanPreflight plan,
    GuestBackupArchive selected,
    GuestBackupArchiveInventory listing,
  ) {
    if (!_isRestoreHandoffScopeCurrent(plan, selected, listing) ||
        !widget.controller.canInspectRestoreArchiveConfig(plan)) {
      return const SizedBox.shrink();
    }
    final review = _archiveConfigReview;
    if (review?.retired.isCompleted == true) return const SizedBox.shrink();
    final evidence = review?.value;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (review == null)
            Builder(
              builder: (context) => OutlinedButton(
                key: const Key('guest-inspect-archive-config'),
                onPressed: () => unawaited(
                  _inspectSelectedArchiveConfiguration(
                    plan,
                    selected,
                    listing,
                    DefaultTabController.of(context),
                  ),
                ),
                child: const Text('Inspect archive configuration'),
              ),
            )
          else
            Semantics(
              liveRegion: true,
              container: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (review.loading)
                    const Text('Inspecting archive configuration…')
                  else if (evidence == null)
                    const Text(
                      'Archive configuration could not be inspected. '
                      'Run a new preflight to check again.',
                    )
                  else ...[
                    Text(
                      'Archive configuration declarations',
                      style: theme.textTheme.labelLarge,
                    ),
                    if (evidence.findings.isEmpty)
                      const Text('No reviewed declarations were found.'),
                    for (final finding in RestoreArchiveFinding.values)
                      if (evidence.findings.contains(finding))
                        Text(switch (finding) {
                          RestoreArchiveFinding.autoStartDeclared =>
                            'Automatic startup declared',
                          RestoreArchiveFinding.networkDeclared =>
                            'Network interface declared',
                          RestoreArchiveFinding.hostDeviceOrShareDeclared =>
                            'Host device or share declared',
                          RestoreArchiveFinding.mountDeclared =>
                            'Mount declared',
                          RestoreArchiveFinding.hookDeclared =>
                            'Hook script declared',
                        }),
                    const Text(
                      'Target isolation and required free capacity were not verified.',
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _restoreResultCard(
    GuestRestorePlanPreflight plan, {
    required GuestBackupArchive selected,
    required GuestBackupArchiveInventory listing,
    RestoreTestRecord? reportedTest,
  }) {
    final observedAt = restorePlanLoadedAt;
    final handoff =
        observedAt != null &&
            _isRestoreHandoffScopeCurrent(plan, selected, listing)
        ? RecoveryHandoff.fromPreflight(
            plan: plan,
            observedAt: observedAt,
            now: DateTime.now(),
            reportedTest: reportedTest,
          )
        : null;
    final source = plan.sourceArchive;
    final created = source.createdAt;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final complete = plan.preflightComplete;
    String sourceGrantLabel(RestoreSourceGrant grant) => switch (grant) {
      RestoreSourceGrant.reported => 'Reported',
      RestoreSourceGrant.missing => 'Not reported',
      RestoreSourceGrant.denied => 'Check denied',
      RestoreSourceGrant.unavailable => 'Not confirmed',
      RestoreSourceGrant.notChecked => 'Not checked',
    };
    final checks = [
      (
        plan.sourceArchiveVisible && plan.sourceStorageUsable,
        'Source archive visible and source storage usable',
        'Source archive or storage could not be confirmed',
      ),
      (
        plan.targetNodeOnline,
        'Target node online',
        'Target node not confirmed online',
      ),
      (
        plan.targetVmidAvailable,
        'Target VMID was free when checked',
        'Target VMID not confirmed free',
      ),
      (
        plan.storageReadComplete,
        'Storage check complete',
        'Storage check incomplete',
      ),
      (
        plan.targetStorageUsable,
        'Target storage active and compatible',
        'Target storage not confirmed active and compatible',
      ),
      (
        plan.vmAllocateAvailable,
        'VM.Allocate permission reported',
        'VM.Allocate not confirmed',
      ),
      (
        plan.datastoreAllocateSpaceAvailable,
        'Datastore.AllocateSpace permission reported',
        'Datastore.AllocateSpace not confirmed',
      ),
    ];
    return GuestDetailSection(
      key: const Key('guest-restore-plan-preflight'),
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                plan.headline,
                key: const Key('guest-restore-plan-headline'),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: complete ? colors.onSurface : colors.error,
                ),
              ),
            ),
            Text(
              'Read-only restore preflight'
              '${restorePlanLoadedAt != null ? ' • checked ${formatAge(restorePlanLoadedAt!)}' : ''}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'No restore request has been submitted. Archive integrity and recoverability were not tested.',
            ),
            const Text('This check does not reserve the VMID.'),
            _archiveConfigurationReview(plan, selected, listing),
            if (handoff != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const Key('guest-open-restore-handoff'),
                  onPressed: () =>
                      _openRestoreHandoff(handoff, plan, selected, listing),
                  icon: const Icon(Icons.checklist_outlined),
                  label: const Text('Open handoff'),
                ),
              ),
            ],
            if (plan.sourceArchiveVisible) ...[
              const Divider(height: 24),
              Text(
                'Source archive re-confirmed',
                style: theme.textTheme.titleSmall,
              ),
              Text('Volume: ${source.volid}'),
              if (created == null)
                const Text('Creation time not reported.')
              else if (canReportRestoreTest(source))
                Text('Created: ${archiveTimestamp(created)}')
              else
                const Text('Reported creation time is unreliable.'),
              if (reportedTest != null) ...[
                const SizedBox(height: 8),
                Text(
                  'External restore test for this archive',
                  style: theme.textTheme.titleSmall,
                ),
                Text(reportedRestoreTest(reportedTest)),
                const Text('Not verified by VirtHelm.'),
              ],
            ],
            const Divider(height: 24),
            Text('Source access', style: theme.textTheme.titleSmall),
            Text(
              'VM.Backup: ${sourceGrantLabel(plan.sourceVmBackup)}',
              key: const Key('guest-restore-source-vm-backup'),
            ),
            Text(
              'Datastore.AllocateSpace: '
              '${sourceGrantLabel(plan.sourceDatastoreAllocateSpace)}',
              key: const Key('guest-restore-source-storage-permission'),
            ),
            const Divider(height: 24),
            Text(
              'Destination: VMID ${plan.targetVmid}',
              style: theme.textTheme.titleSmall,
            ),
            Text('Node: ${plan.targetNode}'),
            Text('Storage: ${plan.targetStorage}'),
            if (plan.blockers.isNotEmpty) ...[
              const SizedBox(height: 12),
              Semantics(
                header: true,
                child: Text(
                  'Why this plan is blocked',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              for (final blocker in plan.blockers)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text('• $blocker'),
                ),
            ],
            const SizedBox(height: 12),
            for (final (passed, passText, unknownText) in checks)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      passed ? Icons.check_circle_outline : Icons.info_outline,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(passed ? passText : unknownText)),
                  ],
                ),
              ),
            const Divider(height: 24),
            if (plan.sourceArchiveVisible)
              Text('Archive size: ${formatBytes(plan.sourceArchive.sizeBytes)}')
            else
              const Text('Selected archive metadata was not re-confirmed.'),
            Text(
              'Available on target: ${formatBytes(plan.targetStorageAvailableBytes)}',
            ),
            const SizedBox(height: 4),
            Text(
              plan.sourceArchiveVisible
                  ? 'Archive size is compressed metadata, not an estimate of the restored disk size.'
                  : 'Available bytes do not show how much space a restore requires.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _recoveryTab(Guest? guest) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
          child: Material(
            color: Colors.transparent,
            shape: Border(bottom: BorderSide(color: theme.dividerColor)),
            child: PopupMenuButton<_RecoverySection>(
              key: const Key('guest-recovery-sections'),
              tooltip: 'Choose recovery section',
              initialValue: _recoverySection,
              onSelected: (section) {
                if (!_currentSession || section == _recoverySection) return;
                setState(() {
                  _restoreCoverageListing = null;
                  _recoverySection = section;
                });
              },
              itemBuilder: (context) => [
                for (final section in _RecoverySection.values)
                  CheckedPopupMenuItem(
                    key: ValueKey('guest-recovery-${section.name}'),
                    value: section,
                    checked: _recoverySection == section,
                    child: Text(section.label),
                  ),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(_recoverySection.icon, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _recoverySection.label,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.expand_more_rounded),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: KeyedSubtree(
            key: ValueKey(_recoverySection),
            child: _tabList(
              key: const Key('guest-recovery-list'),
              children: switch (_recoverySection) {
                _RecoverySection.snapshots => _recoverySnapshots(guest),
                _RecoverySection.backups => _recoveryBackups(guest),
                _RecoverySection.evidence => _recoveryEvidence(guest),
              },
            ),
          ),
        ),
      ],
    );
  }

  bool _canOpenSnapshotAncestry(
    GuestSnapshotInventory snapshots,
    GuestSnapshotScope scope,
  ) =>
      mounted &&
      _currentSession &&
      !_snapshots.loading &&
      !submitting &&
      currentGuest() != null &&
      identical(_snapshots.value, snapshots) &&
      scope == _snapshots.scope &&
      scope == _currentSnapshotScope();

  void _openSnapshotAncestry(
    GuestSnapshotInventory snapshots,
    GuestSnapshotScope scope,
  ) {
    if (!_canOpenSnapshotAncestry(snapshots, scope)) return;
    final ancestry = SnapshotAncestry.fromInventory(snapshots);
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => SnapshotAncestryPage(
            controller: widget.controller,
            ancestry: ancestry,
            isStillLoaded: () => _canOpenSnapshotAncestry(snapshots, scope),
          ),
        ),
      ),
    );
  }

  List<Widget> _recoverySnapshots(Guest? guest) {
    final currentScope = _currentSnapshotScope();
    final ancestryScope = _snapshots.scope;
    final visibleSnapshots =
        !_snapshots.loading &&
            currentScope != null &&
            currentScope == ancestryScope
        ? _snapshots.value
        : null;
    final snapshots = visibleSnapshots?.snapshots ?? const <GuestSnapshot>[];
    final canReviewSnapshots = visibleSnapshots?.isComplete == true;
    final omitted = visibleSnapshots?.malformedRecords ?? 0;
    final recoveryPoints = snapshots.where((item) => !item.isCurrent).length;
    final scheme = Theme.of(context).colorScheme;
    final snapshotCreateAllowed =
        guest != null &&
        !guest.isTemplate &&
        (guest.isRunning || guest.isStopped) &&
        widget.controller.isInventoryWriteSafe &&
        !widget.controller.refreshing &&
        !widget.controller.isGuestActionBlocked(guest) &&
        !_snapshots.loading &&
        !submitting;
    return [
      const SectionHeading(title: 'Guest snapshots'),
      const SizedBox(height: 6),
      Text(
        'Snapshots are guest recovery points, not backups. Load them to '
        'review the available rollback and deletion options.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              key: const Key('guest-load-snapshots'),
              onPressed: currentScope == null || _snapshots.loading
                  ? null
                  : loadSnapshots,
              icon: _snapshots.loading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.restore_rounded),
              label: Text(
                visibleSnapshots == null
                    ? 'Load snapshots'
                    : 'Refresh snapshots',
              ),
            ),
            FilledButton.icon(
              key: const Key('guest-create-snapshot'),
              onPressed: snapshotCreateAllowed
                  ? () => _openSnapshotCreate(guest)
                  : null,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Create snapshot'),
            ),
          ],
        ),
      ),
      if (currentScope != null &&
          currentScope == ancestryScope &&
          _snapshots.error != null) ...[
        const SizedBox(height: 10),
        Text(_snapshots.error!, style: TextStyle(color: scheme.error)),
      ],
      if (visibleSnapshots != null && guest != null) ...[
        const SizedBox(height: 10),
        if (snapshots.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('view-snapshot-ancestry'),
              onPressed:
                  ancestryScope != null &&
                      _canOpenSnapshotAncestry(visibleSnapshots, ancestryScope)
                  ? () => _openSnapshotAncestry(visibleSnapshots, ancestryScope)
                  : null,
              icon: const Icon(Icons.account_tree_outlined),
              label: const Text('View ancestry'),
            ),
          ),
        Text(
          '$recoveryPoints ${canReviewSnapshots ? '' : 'visible '}snapshot${recoveryPoints == 1 ? '' : 's'}'
          '${omitted > 0 ? ' • $omitted unusable record${omitted == 1 ? '' : 's'} omitted' : ''}'
          '${visibleSnapshots.scanLimited
              ? ' • list too large to verify'
              : visibleSnapshots.truncated
              ? ' • response truncated locally'
              : ''}'
          '${_snapshots.loadedAt != null ? ' • loaded ${formatAge(_snapshots.loadedAt!)}' : ''}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (!canReviewSnapshots)
          const Text(
            'Refresh snapshots before reviewing rollback or deletion.',
          ),
        if (snapshots.isEmpty)
          GuestDetailSection(
            child: ListTile(
              leading: const Icon(Icons.restore_page_outlined),
              title: Text(
                canReviewSnapshots
                    ? 'No snapshots reported'
                    : 'No usable snapshot entries',
              ),
            ),
          ),
        for (final snapshot in snapshots)
          GuestDetailSection(
            child: ListTile(
              key: Key('guest-snapshot-${snapshot.name}'),
              onTap: snapshot.isCurrent || !canReviewSnapshots
                  ? null
                  : () => _openSnapshotActions(guest, snapshot),
              leading: Icon(
                snapshot.isCurrent
                    ? Icons.radio_button_checked_rounded
                    : Icons.restore_page_rounded,
              ),
              title: Text(snapshot.isCurrent ? 'Current state' : snapshot.name),
              subtitle: Text(
                snapshot.isCurrent || !canReviewSnapshots
                    ? _snapshotSubtitle(snapshot)
                    : '${_snapshotSubtitle(snapshot)}\n'
                          'Tap for rollback or delete',
              ),
              trailing: snapshot.isCurrent || !canReviewSnapshots
                  ? null
                  : const Icon(Icons.chevron_right_rounded),
            ),
          ),
      ],
    ];
  }

  String? _effectiveBackupArchiveStorage(List<String> storages) {
    final selected = selectedBackupArchiveStorage;
    return storages.contains(selected)
        ? selected
        : storages.length == 1
        ? storages.single
        : null;
  }

  GuestBackupArchiveInventory? _visibleBackupArchives(
    Guest? guest,
    String? storage,
  ) =>
      guest != null &&
          _archiveSession != null &&
          _backupArchiveSession(storage) == _archiveSession &&
          backupArchiveInventory?.storage == storage
      ? backupArchiveInventory
      : null;

  Map<GuestBackupArchive, RestoreTestRecord> _visibleRestoreTests(
    GuestBackupArchiveInventory? listing,
  ) {
    final profile = widget.controller.active;
    if (profile == null ||
        !_currentSession ||
        listing == null ||
        listing.incomplete) {
      return const {};
    }
    return widget.controller.repository.readRestoreTests(
      profile,
      listing.archives,
    );
  }

  RestoreTestRecord? _reportForRestorePlan(
    GuestRestorePlanPreflight plan,
    GuestBackupArchive selected,
    Map<GuestBackupArchive, RestoreTestRecord> visibleReports,
  ) {
    final report = visibleReports[selected];
    final profile = widget.controller.active;
    if (report == null || profile == null || !plan.sourceArchiveVisible) {
      return null;
    }
    // A reused volume path or changed size does not inherit the old report.
    return restoreTestKey(profile, selected) ==
            restoreTestKey(profile, plan.sourceArchive)
        ? report
        : null;
  }

  Future<void> _editRestoreTest(
    Guest guest,
    GuestBackupArchiveInventory listing,
    GuestBackupArchive archive,
    RestoreTestRecord? initial,
  ) async {
    final controller = widget.controller;
    final profile = controller.active;
    final session = _archiveSession;
    if (profile == null ||
        session == null ||
        listing.incomplete ||
        !listing.archives.contains(archive) ||
        archive.node != guest.node ||
        archive.kind != guest.kind ||
        archive.vmid != guest.vmid) {
      return;
    }

    bool current() =>
        mounted &&
        identical(widget.controller, controller) &&
        _currentSession &&
        identical(currentGuest(), guest) &&
        !controller.refreshing &&
        controller.repository.canEditRestoreTests(profile.id) &&
        !loadingBackupArchives &&
        _archiveSession == session &&
        identical(_visibleBackupArchives(guest, archive.storage), listing) &&
        canReportRestoreTest(archive);
    if (!current() || ModalRoute.of(context)?.isCurrent != true) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => RestoreTestDialog(
        archive: archive,
        connection:
            'Connection: ${profile.name}'
            '${profile.allowInvalidCertificates ? '\nINSECURE: server certificate verification is disabled.' : ''}',
        initial: initial,
        changes: controller,
        isCurrent: current,
        save: (report) async {
          await controller.repository.saveRestoreTest(
            profile,
            archive,
            report,
            canWrite: current,
          );
          if (current()) setState(() {});
        },
      ),
    );
  }

  String _reportedTestEvidence(
    GuestBackupArchiveInventory? listing,
    Map<GuestBackupArchive, RestoreTestRecord> reports,
  ) {
    if (listing == null || listing.incomplete) {
      return 'Load a complete archive list in Backups to see local reports.';
    }
    if (!listing.archives.any(canReportRestoreTest)) {
      return 'No dated archive is available for a local report.';
    }
    if (reports.isEmpty) {
      return 'No local report for these archives. Record an external test in Backups.';
    }
    final latest = reports.entries.reduce(
      (a, b) => b.value.day.compareTo(a.value.day) > 0 ? b : a,
    );
    final ties = reports.values
        .where((item) => item.day == latest.value.day)
        .length;
    if (ties > 1) {
      return 'User-reported • $ties reports on ${latest.value.day} UTC. '
          'See Backups for each result. Not verified by VirtHelm.';
    }
    return '${reportedRestoreTest(latest.value)}\n${latest.key.volid}\n'
        'Latest report for the visible archives on this device. Not verified by VirtHelm.';
  }

  RestoreTestCoverage? _restoreTestCoverage(
    Guest? guest,
    GuestBackupArchiveInventory? listing,
    Map<GuestBackupArchive, RestoreTestRecord> reports,
  ) {
    final observedAt = backupArchivesLoadedAt;
    if (guest == null ||
        listing == null ||
        observedAt == null ||
        !_currentSession ||
        widget.controller.refreshing ||
        loadingBackupArchives ||
        _restoreCoverageArchiveSequence != _archiveSequence ||
        observedAt.isAfter(DateTime.now())) {
      return null;
    }
    return RestoreTestCoverage.fromListing(
      guest: guest,
      listing: listing,
      observedAt: observedAt,
      reports: reports,
    );
  }

  void _openRecoveryWindow(
    BuildContext panelContext,
    GuestBackupArchiveInventory listing,
    int sequence,
    int epoch,
  ) {
    if (!mounted ||
        !panelContext.mounted ||
        ModalRoute.of(panelContext)?.isCurrent != true ||
        _recoverySection != _RecoverySection.evidence ||
        _restoreCoverageEpoch != epoch ||
        _consumedWindowSequence == sequence) {
      return;
    }
    final tabs = DefaultTabController.of(panelContext);
    if (tabs.index != _GuestSectionMenu.sections.length - 1 ||
        tabs.indexIsChanging ||
        tabs.offset != 0) {
      return;
    }
    final controller = widget.controller;
    final capturedSession = _archiveSession;
    final observed = backupArchivesLoadedAt;
    if (capturedSession == null || observed == null) return;
    bool current() {
      if (!mounted ||
          !identical(widget.controller, controller) ||
          !_currentSession ||
          controller.refreshing ||
          loadingBackupArchives ||
          _archiveSequence != sequence ||
          _restoreCoverageArchiveSequence != sequence ||
          _archiveSession != capturedSession ||
          observed.isAfter(DateTime.now())) {
        return false;
      }
      final guest = currentGuest();
      final storage = _effectiveBackupArchiveStorage(_backupStorageIds(guest));
      return identical(listing, _visibleBackupArchives(guest, storage));
    }

    final guest = currentGuest();
    if (guest == null || !current()) return;
    final source = PveRecoveryWindowSource.fromListing(
      guest: guest,
      listing: listing,
      observedAt: observed,
      reviewedAt: DateTime.now(),
      reports: _visibleRestoreTests(listing),
    );
    setState(() => _consumedWindowSequence = sequence);
    // An ambiguous identity or unreliable timestamp also consumes the stale
    // source. Do not leave an inert-looking actionable control behind.
    if (source == null) return;
    Navigator.of(panelContext).push<void>(
      RecoveryWindowRoute(
        builder: (_) => RecoveryWindowPage(
          source: source,
          changes: controller,
          current: current,
        ),
      ),
    );
  }

  void _openRestoreCoverageFilter(
    BuildContext panelContext,
    GuestBackupArchiveInventory listing,
    int sequence,
    int coverageEpoch,
  ) {
    if (!mounted ||
        !panelContext.mounted ||
        ModalRoute.of(panelContext)?.isCurrent != true ||
        _recoverySection != _RecoverySection.evidence ||
        _archiveSequence != sequence ||
        _restoreCoverageEpoch != coverageEpoch) {
      return;
    }
    final tabs = DefaultTabController.of(panelContext);
    if (tabs.index != _GuestSectionMenu.sections.length - 1 ||
        tabs.indexIsChanging ||
        tabs.offset != 0) {
      return;
    }
    final guest = currentGuest();
    final storage = _effectiveBackupArchiveStorage(_backupStorageIds(guest));
    final visible = _visibleBackupArchives(guest, storage);
    if (!identical(visible, listing)) return;
    final coverage = _restoreTestCoverage(
      guest,
      visible,
      _visibleRestoreTests(visible),
    );
    if (coverage == null || coverage.withoutReports.isEmpty) return;
    setState(() {
      _restoreCoverageListing = listing;
      _recoverySection = _RecoverySection.backups;
    });
  }

  List<Widget> _archivesWithoutRestoreReports(
    GuestBackupArchiveInventory listing,
    RestoreTestCoverage coverage,
  ) => [
    const SectionHeading(title: 'Archives without a matching local report'),
    const SizedBox(height: 8),
    Text('Selected storage: ${listing.storage}'),
    const Text(
      'No matching report on this device does not mean no test was run.',
    ),
    const SizedBox(height: 8),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton(
        onPressed: () {
          if (!mounted ||
              _recoverySection != _RecoverySection.backups ||
              !identical(_restoreCoverageListing, listing)) {
            return;
          }
          setState(() => _restoreCoverageListing = null);
        },
        child: const Text('Show all archives'),
      ),
    ),
    for (final archive in coverage.withoutReports)
      GuestDetailSection(
        child: ListTile(
          title: Text(archive.displayName),
          subtitle: Text(
            'Reported creation: ${archiveTimestamp(archive.createdAt!)}',
          ),
        ),
      ),
  ];

  List<Widget> _recoveryBackups(Guest? guest) {
    final backupStorages = _backupStorageIds(guest);
    final effectiveBackupArchiveStorage = _effectiveBackupArchiveStorage(
      backupStorages,
    );
    final visibleBackupArchives = _visibleBackupArchives(
      guest,
      effectiveBackupArchiveStorage,
    );
    final reports = _visibleRestoreTests(visibleBackupArchives);
    if (visibleBackupArchives != null &&
        identical(_restoreCoverageListing, visibleBackupArchives)) {
      final coverage = _restoreTestCoverage(
        guest,
        visibleBackupArchives,
        reports,
      );
      if (coverage == null) {
        return [
          const Text(
            'This restore-test coverage review is no longer available.',
          ),
        ];
      }
      return _archivesWithoutRestoreReports(visibleBackupArchives, coverage);
    }
    final canEditReports = widget.controller.repository.canEditRestoreTests(
      widget.profileId,
    );
    final backupArchives =
        visibleBackupArchives?.archives ?? const <GuestBackupArchive>[];
    final observedAt = backupArchivesLoadedAt;
    final recoveryPoints =
        !loadingBackupArchives &&
            visibleBackupArchives != null &&
            backupArchives.isNotEmpty &&
            guest != null &&
            observedAt != null
        ? BackupRecoveryPoints.fromInventory(
            guest: guest,
            inventory: visibleBackupArchives,
            observedAt: observedAt,
          )
        : null;
    final restoreTargetStorages = _restoreTargetStorageIds(guest);
    final visibleRestorePlan =
        guest != null &&
            restorePlan != null &&
            backupArchives.any(
              (archive) => archive.volid == restorePlan!.sourceArchive.volid,
            ) &&
            restoreTargetStorages.contains(restorePlan!.targetStorage)
        ? restorePlan
        : null;
    final scheme = Theme.of(context).colorScheme;
    final backupAllowed =
        guest != null &&
        !guest.isTemplate &&
        (guest.isRunning || guest.isStopped) &&
        backupStorages.isNotEmpty &&
        widget.controller.isInventoryWriteSafe &&
        !widget.controller.refreshing &&
        !widget.controller.isGuestActionBlocked(guest) &&
        !submitting;
    final theme = Theme.of(context);
    return [
      const SectionHeading(title: 'One-off backup'),
      const SizedBox(height: 6),
      Text(
        'Review a backup to storage on this node. Starting a backup '
        'does not verify the resulting archive.',
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonalIcon(
          key: const Key('guest-start-backup'),
          onPressed: backupAllowed ? () => _openBackup(guest) : null,
          icon: const Icon(Icons.backup_outlined),
          label: const Text('Review backup'),
        ),
      ),
      const SizedBox(height: 22),
      const SectionHeading(title: 'Backup archives'),
      const SizedBox(height: 6),
      Text(
        'Read-only storage content for this exact VMID and QEMU/LXC type. '
        'A visible archive is stronger evidence than task history alone, but '
        'VirtHelm does not inspect archive contents, verify integrity, or test restore.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 10),
      if (backupStorages.isEmpty)
        const GuestDetailSection(
          child: ListTile(
            leading: Icon(Icons.inventory_2_outlined),
            title: Text('No backup storage available'),
            subtitle: Text(
              'No enabled, active storage advertising backup content is visible '
              'on this guest node.',
            ),
          ),
        )
      else
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 280,
              child: DropdownButton<String>(
                key: const Key('guest-backup-archive-storage'),
                value: effectiveBackupArchiveStorage,
                hint: const Text('Choose backup storage'),
                isExpanded: true,
                items: [
                  for (final storage in backupStorages)
                    DropdownMenuItem(value: storage, child: Text(storage)),
                ],
                onChanged: loadingBackupArchives
                    ? null
                    : (value) {
                        setState(() {
                          selectedBackupArchiveStorage = value;
                          _clearArchiveRead();
                        });
                      },
              ),
            ),
            FilledButton.tonalIcon(
              key: const Key('guest-load-backup-archives'),
              onPressed:
                  guest == null ||
                      _backupArchiveSession(effectiveBackupArchiveStorage) ==
                          null ||
                      loadingBackupArchives
                  ? null
                  : loadBackupArchives,
              icon: loadingBackupArchives
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.inventory_2_outlined),
              label: Text(
                loadingBackupArchives
                    ? 'Checking archives…'
                    : visibleBackupArchives == null
                    ? 'Load archives'
                    : 'Refresh archives',
              ),
            ),
          ],
        ),
      if (guest != null &&
          effectiveBackupArchiveStorage != null &&
          _backupArchiveSession(effectiveBackupArchiveStorage) == null) ...[
        const SizedBox(height: 10),
        const Text('Reconnect or refresh storage before loading archives.'),
      ],
      if (guest != null && backupArchiveError != null) ...[
        const SizedBox(height: 10),
        Text(backupArchiveError!, style: TextStyle(color: scheme.error)),
      ],
      if (visibleBackupArchives != null) ...[
        const SizedBox(height: 10),
        Text(
          '${backupArchives.length} archive${backupArchives.length == 1 ? '' : 's'}'
          ' on ${visibleBackupArchives.storage}'
          '${visibleBackupArchives.ignoredRecords > 0 ? ' • ${visibleBackupArchives.ignoredRecords} unusable row(s) ignored' : ''}'
          '${visibleBackupArchives.scanLimited
              ? ' • list too large to verify'
              : visibleBackupArchives.truncated
              ? ' • response truncated locally'
              : ''}'
          '${backupArchivesLoadedAt != null ? ' • loaded ${formatAge(backupArchivesLoadedAt!)}' : ''}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (recoveryPoints != null) ...[
          BackupRecoveryPointHistory(
            key: ObjectKey(visibleBackupArchives),
            storage: visibleBackupArchives.storage,
            points: recoveryPoints,
          ),
          const SizedBox(height: 8),
        ],
        if (!canEditReports)
          const Text(
            'Restart VirtHelm before editing restore test reports. Any reports '
            'restored after the failed token edit are visible only in this session.',
          ),
        if (backupArchives.isEmpty)
          GuestDetailSection(
            child: ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(
                visibleBackupArchives.incomplete
                    ? 'Archive list incomplete'
                    : 'No backup archive reported',
              ),
              subtitle: Text(
                visibleBackupArchives.incomplete
                    ? 'The response does not establish whether a matching backup exists.'
                    : 'PVE did not report backup content matching this guest on the selected storage.',
              ),
            ),
          ),
        for (final (index, archive) in backupArchives.indexed) ...[
          GuestDetailSection(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    index == 0 && canReportRestoreTest(archive)
                        ? '${visibleBackupArchives.incomplete ? 'Latest visible' : 'Latest'} • ${archive.displayName}'
                        : archive.displayName,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(_backupArchiveSubtitle(archive)),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    key: ValueKey<String>('guest-plan-restore-$index'),
                    onPressed:
                        restoreTargetStorages.isEmpty ||
                            widget.controller.refreshing ||
                            loadingBackupArchives ||
                            loadingRestorePlan ||
                            submitting
                        ? null
                        : () => _openRestorePlan(guest!, archive),
                    icon: const Icon(Icons.rule_folder_outlined),
                    label: const Text('Plan restore'),
                  ),
                  if (restoreTargetStorages.isEmpty)
                    const Text('No compatible target storage on this node.'),
                  if (!visibleBackupArchives.incomplete &&
                      canReportRestoreTest(archive)) ...[
                    if (reports[archive] case final report?)
                      Text(reportedRestoreTest(report)),
                    if (canEditReports)
                      TextButton.icon(
                        key: ValueKey('restore-test-$index'),
                        onPressed: widget.controller.refreshing
                            ? null
                            : () => _editRestoreTest(
                                guest!,
                                visibleBackupArchives,
                                archive,
                                reports[archive],
                              ),
                        icon: const Icon(Icons.edit_note),
                        label: Text(
                          reports.containsKey(archive)
                              ? 'Edit restore test'
                              : 'Record restore test',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          if (identical(_restoreArchive, archive)) ...[
            if (loadingRestorePlan)
              ListTile(
                leading: const Icon(Icons.rule_folder_outlined),
                title: Semantics(
                  liveRegion: true,
                  child: const Text('Checking restore target…'),
                ),
              ),
            if (restorePlanError case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(error, style: TextStyle(color: scheme.error)),
                ),
              ),
            if (visibleRestorePlan case final plan?)
              _restoreResultCard(
                plan,
                selected: archive,
                listing: visibleBackupArchives,
                reportedTest: _reportForRestorePlan(plan, archive, reports),
              ),
          ],
        ],
        const SizedBox(height: 6),
        Text(
          'Archive visibility is not a checksum, PBS verification result, '
          'restore test, or recoverability guarantee.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ];
  }

  List<Widget> _recoveryEvidence(Guest? guest) {
    final backupTasks = _backupTasks(guest);
    final incompleteTaskHistory =
        widget.controller.serverTaskMessage != null ||
        widget.controller.refreshing;
    final archiveStorage = _effectiveBackupArchiveStorage(
      _backupStorageIds(guest),
    );
    final visibleBackupArchives = _visibleBackupArchives(guest, archiveStorage);
    final backupValidation = GuestBackupValidationAssessment.evaluate(
      archives: visibleBackupArchives,
      backupTasks: incompleteTaskHistory ? const [] : backupTasks,
    );
    final restoreReports = _visibleRestoreTests(visibleBackupArchives);
    final coverage = _restoreTestCoverage(
      guest,
      visibleBackupArchives,
      restoreReports,
    );
    final archiveSequence = _archiveSequence;
    final coverageEpoch = _restoreCoverageEpoch;
    final scheme = Theme.of(context).colorScheme;
    final scanScope = guest == null || !_currentSession
        ? null
        : widget.controller.guestBackupScanScope(
            profileId: widget.profileId,
            generation: widget.generation,
            guest: guest,
          );
    return [
      GuestDetailSection(
        key: const Key('guest-backup-validation-confidence'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.fact_check_outlined),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            'Backup validation confidence',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            loadingBackupArchives
                                ? 'Checking archives…'
                                : backupValidation.headline,
                            key: const Key('guest-backup-validation-headline'),
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(switch (backupValidation.confidence) {
                BackupValidationConfidence.partial =>
                  'A matching archive is visible, but neither the archive list nor task history verifies it.',
                BackupValidationConfidence.incomplete =>
                  'No matching archive was confirmed from this incomplete response.',
                BackupValidationConfidence.insufficient =>
                  'The selected storage reported no matching archive. Recent task success cannot upgrade this result.',
                BackupValidationConfidence.notAssessed =>
                  loadingBackupArchives
                      ? 'Waiting for the current storage response.'
                      : 'Archive visibility has not been loaded for the selected storage.',
              }, style: Theme.of(context).textTheme.bodySmall),
              if (guest != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const Key('guest-backup-evidence-open-backups'),
                    onPressed: () {
                      if (!mounted ||
                          currentGuest() == null ||
                          _recoverySection != _RecoverySection.evidence) {
                        return;
                      }
                      setState(
                        () => _recoverySection = _RecoverySection.backups,
                      );
                    },
                    icon: const Icon(Icons.backup_outlined),
                    label: const Text('Open Backups'),
                  ),
                ),
              ],
              const Divider(height: 24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('Archive visibility and identity'),
                subtitle: Text(
                  _backupValidationArchiveText(
                    backupValidation,
                    selectedStorage: archiveStorage,
                    listing: visibleBackupArchives,
                  ),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.task_alt_outlined),
                title: const Text('Recent backup task evidence'),
                subtitle: Text(
                  incompleteTaskHistory
                      ? 'Task evidence unavailable while history is incomplete.'
                      : _backupValidationTaskText(backupValidation),
                ),
              ),
              const ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.verified_outlined),
                title: Text('Integrity verification'),
                subtitle: Text(
                  'Unavailable in this PVE-only workflow. No PBS verification result or checksum validation is consumed.',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.settings_backup_restore_outlined),
                title: const Text('Restore test'),
                subtitle: Text(
                  _reportedTestEvidence(visibleBackupArchives, restoreReports),
                ),
              ),
              Builder(
                builder: (panelContext) {
                  final windowAvailable =
                      coverage != null &&
                      visibleBackupArchives != null &&
                      _consumedWindowSequence != archiveSequence &&
                      PveRecoveryWindowSource.supportsListing(
                        visibleBackupArchives,
                      );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OutlinedButton(
                        key: const Key('guest-review-recovery-window'),
                        onPressed: windowAvailable
                            ? () => _openRecoveryWindow(
                                panelContext,
                                visibleBackupArchives,
                                archiveSequence,
                                coverageEpoch,
                              )
                            : null,
                        child: const Text('Review recovery window'),
                      ),
                      if (!windowAvailable)
                        Text(
                          coverage != null &&
                                  _consumedWindowSequence != archiveSequence
                              ? 'An archive identifier, size or timestamp cannot be compared unambiguously.'
                              : 'Load a fresh, complete archive list in Backups to review a recovery window.',
                        ),
                    ],
                  );
                },
              ),
              Builder(
                builder: (panelContext) => RestoreTestCoveragePanel(
                  key: ValueKey((visibleBackupArchives, coverageEpoch)),
                  coverage: coverage,
                  unavailable: visibleBackupArchives == null
                      ? 'Load current archives in Backups to review coverage.'
                      : _restoreCoverageArchiveSequence != _archiveSequence
                      ? 'Refresh archives in Backups to start a new coverage review.'
                      : visibleBackupArchives.incomplete
                      ? 'The archive list is incomplete. Coverage is not available.'
                      : 'Coverage requires current, unambiguous archive identities '
                            'and usable creation times.',
                  onReview:
                      coverage == null ||
                          coverage.withoutReports.isEmpty ||
                          visibleBackupArchives == null
                      ? null
                      : () => _openRestoreCoverageFilter(
                          panelContext,
                          visibleBackupArchives,
                          archiveSequence,
                          coverageEpoch,
                        ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'This card is evidence classification only. It is not a recoverability guarantee and never authorizes restore.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      if (guest != null)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('compare-guest-backup-storage'),
            onPressed: scanScope == null
                ? null
                : () {
                    if (!widget.controller.isGuestBackupScanCurrent(
                      scanScope,
                    )) {
                      return;
                    }
                    unawaited(
                      Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => GuestBackupOverviewPage(
                            controller: widget.controller,
                            scope: scanScope,
                          ),
                        ),
                      ),
                    );
                  },
            icon: const Icon(Icons.storage_outlined),
            label: const Text('Compare backup storage'),
          ),
        ),
      if (guest != null && scanScope == null)
        Text(
          'Needs fresh guest and backup storage readings.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      const SizedBox(height: 22),
      const SectionHeading(title: 'Recent backup tasks'),
      const SizedBox(height: 6),
      Text(
        'Recent Proxmox vzdump tasks for this node and VMID. A successful '
        'task does not by itself prove a matching archive is still visible, '
        'verified, or restorable; load archive visibility separately.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      if (widget.controller.serverTaskMessage != null) ...[
        const SizedBox(height: 8),
        Text(
          'Recent task history is incomplete: '
          '${widget.controller.serverTaskMessage}',
          style: TextStyle(color: scheme.error),
        ),
      ],
      const SizedBox(height: 8),
      if (backupTasks.isEmpty)
        const GuestDetailSection(
          child: ListTile(
            leading: Icon(Icons.backup_outlined),
            title: Text('No recent backup task visible'),
            subtitle: Text(
              'No matching task for this node and VMID in recent history.',
            ),
          ),
        ),
      for (final task in backupTasks)
        GuestDetailSection(
          child: ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: Text('Backup task • ${task.stateLabel}'),
            subtitle: Text(_backupTaskSubtitle(task)),
          ),
        ),
    ];
  }

  Widget _actionFooter({
    required String? notice,
    required bool warning,
    required ColorScheme scheme,
    required Widget controls,
  }) => SafeArea(
    top: false,
    child: Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null) ...[
            Semantics(
              key: const Key('guest-action-notice'),
              container: true,
              liveRegion: warning,
              child: Text(
                notice,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: warning ? scheme.error : scheme.onSurfaceVariant,
                  fontWeight: warning ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
          controls,
        ],
      ),
    ),
  );

  Widget _actionBar(
    Guest? guest,
    bool allowed,
    String? guardReason,
    ColorScheme scheme,
  ) {
    final primary = _primaryAction(guest);
    final powerAuthorized = _powerAuthorization != null;
    final canReviewPower = allowed && powerAuthorized && guest != null;
    final canSubmit = canReviewPower && primary.allowedFor(guest);
    final notice =
        guardReason ??
        (powerAuthorized ? null : 'Reconnect before using power actions.');
    final hasMigrationTarget =
        guest != null && _migrationTargets(guest).isNotEmpty;
    final powerButton = FilledButton.icon(
      key: const Key('guest-primary-action'),
      style: primary == GuestAction.start
          ? null
          : FilledButton.styleFrom(
              backgroundColor: scheme.secondaryContainer,
              foregroundColor: scheme.onSecondaryContainer,
            ),
      onPressed: canSubmit ? () => execute(guest, primary) : null,
      icon: submitting
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(_actionIcon(primary)),
      label: Text(submitting ? 'Submitting…' : primary.label),
    );
    final secondaryActions = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          key: const Key('guest-migrate'),
          tooltip: hasMigrationTarget
              ? 'Migrate guest'
              : 'No online migration target',
          onPressed: allowed && guest != null && hasMigrationTarget
              ? () => _openMigration(guest)
              : null,
          icon: const Icon(Icons.swap_horiz_rounded),
        ),
        IconButton(
          key: const Key('guest-delete'),
          tooltip: guest == null
              ? 'Guest unavailable'
              : guest.isTemplate
              ? 'Template deletion unavailable here'
              : !guest.isStopped
              ? 'Stop guest before deletion'
              : 'Delete guest permanently',
          onPressed:
              allowed && guest != null && guest.isStopped && !guest.isTemplate
              ? () => _openDeletion(guest)
              : null,
          icon: Icon(
            Icons.delete_forever_outlined,
            color: allowed && guest?.isStopped == true ? scheme.error : null,
          ),
        ),
        PopupMenuButton<GuestAction>(
          key: const Key('guest-more-actions'),
          enabled: canReviewPower,
          tooltip: 'More power actions',
          onSelected: (action) {
            if (guest != null) execute(guest, action);
          },
          itemBuilder: (context) => [
            for (final action in GuestAction.values.where(
              (option) => option != primary,
            ))
              PopupMenuItem<GuestAction>(
                value: action,
                enabled: canReviewPower && action.allowedFor(guest),
                child: Row(
                  children: [
                    Icon(
                      _actionIcon(action),
                      size: 20,
                      color: action == GuestAction.stop ? scheme.error : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(action.label)),
                  ],
                ),
              ),
          ],
          icon: const Icon(Icons.more_horiz_rounded),
        ),
      ],
    );
    return _actionFooter(
      notice: notice,
      warning: notice != null,
      scheme: scheme,
      controls: LayoutBuilder(
        builder: (context, constraints) {
          // Leave three 48dp action targets plus a gap before allocating
          // width for the scaled power label and icon.
          final labelScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final minimumInlineWidth =
              3 * kMinInteractiveDimension + 8 + 125 * labelScale;
          if (constraints.maxWidth < minimumInlineWidth) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [powerButton, secondaryActions],
            );
          }
          return Row(
            children: [
              Expanded(child: powerButton),
              const SizedBox(width: 8),
              secondaryActions,
            ],
          );
        },
      ),
    );
  }

  Widget _templateCloneBar(
    Guest guest,
    bool allowed,
    String? guardReason,
    ColorScheme scheme,
  ) => _actionFooter(
    notice: guardReason ?? 'Templates can be cloned, not powered on.',
    warning: guardReason != null,
    scheme: scheme,
    controls: FilledButton.icon(
      key: const Key('guest-clone-template'),
      onPressed: allowed ? () => _openTemplateClone(guest) : null,
      icon: const Icon(Icons.copy_all_outlined),
      label: const Text('Clone template'),
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      if (!_currentSession) {
        return Scaffold(
          appBar: AppBar(title: const Text('Guest unavailable')),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Connection changed. Reopen guest details from the active '
                'connection.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        );
      }
      final guest = currentGuest();
      final scheme = Theme.of(context).colorScheme;
      final operationBlocked =
          guest != null && widget.controller.isGuestActionBlocked(guest);
      final powerAllowed =
          guest != null &&
          !guest.isTemplate &&
          widget.controller.isInventoryWriteSafe &&
          !widget.controller.refreshing &&
          !submitting &&
          !operationBlocked;
      final cloneAllowed =
          guest != null &&
          guest.isTemplate &&
          widget.controller.isInventoryWriteSafe &&
          !widget.controller.refreshing &&
          !submitting &&
          !operationBlocked;
      final guardReason = _writeBlockReason(guest, operationBlocked);
      return DefaultTabController(
        length: 6,
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              guest?.name ?? widget.guest.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              const _GuestSectionMenu(),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Refresh',
                onPressed: widget.controller.refresh,
              ),
            ],
            bottom: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorSize: TabBarIndicatorSize.label,
              tabs: [
                for (final (key, label) in _GuestSectionMenu.sections)
                  Tab(key: key, text: label),
              ],
            ),
          ),
          body: TabBarView(
            children: [
              _overviewTab(guest, guardReason: guardReason),
              _accessTab(guest),
              _configurationTab(guest),
              _metricsTab(guest),
              _ioTab(guest),
              _recoveryTab(guest),
            ],
          ),
          bottomNavigationBar: guest?.isTemplate == true
              ? _templateCloneBar(guest!, cloneAllowed, guardReason, scheme)
              : _actionBar(guest, powerAllowed, guardReason, scheme),
        ),
      );
    },
  );
}

/// Keep the swipeable tabs and offer an always-visible, direct route to each
/// section, including tabs that are currently out of view.
class _GuestSectionMenu extends StatelessWidget {
  const _GuestSectionMenu();

  static const sections = [
    (Key('guest-overview-tab'), 'Overview'),
    (Key('guest-access-tab'), 'Access'),
    (Key('guest-configuration-tab'), 'Configuration'),
    (Key('guest-metrics-tab'), 'Metrics'),
    (Key('guest-io-tab'), 'I/O'),
    (Key('guest-recovery-tab'), 'Recovery'),
  ];

  @override
  Widget build(BuildContext context) {
    final controller = DefaultTabController.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => PopupMenuButton<int>(
        key: const Key('guest-sections-menu'),
        icon: const Icon(Icons.list_alt_rounded),
        tooltip: 'Guest sections',
        initialValue: controller.index,
        onSelected: controller.animateTo,
        itemBuilder: (context) => [
          for (final (index, (_, label)) in sections.indexed)
            CheckedPopupMenuItem<int>(
              key: ValueKey('guest-section-$index'),
              value: index,
              checked: controller.index == index,
              child: Text(label),
            ),
        ],
      ),
    );
  }
}
