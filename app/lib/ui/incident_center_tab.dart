import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/device_connectivity.dart';
import '../core/incident_center.dart';
import '../core/incident_history.dart';
import '../core/incident_shift_handoff.dart';
import '../core/app_lock.dart';
import '../core/incident_triage.dart';
import '../core/models.dart';
import 'alert_rules_page.dart';
import 'app_lock_screen.dart';
import 'incident_shift_handoff_page.dart';
import 'foreground_rule_evidence_page.dart';
import 'components.dart';
import 'guest_page.dart';
import 'guest_power_timeline_page.dart';
import 'foreground_route_observer.dart';
import 'incident_node_timeline_page.dart';
import 'node_page.dart';
import 'storage_page.dart';
import 'task_details_page.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';
import 'watch_brief_review.dart';

enum _IncidentFilter { all, critical, warning }

enum _IncidentTriageView { needsReview, acknowledged, earlier, history }

enum _IncidentSourceFilter { all, nodes, tasks, rules }

enum _HistoryReview {
  any('Any review status'),
  reviewed('Reviewed'),
  unreviewed('Not reviewed');

  const _HistoryReview(this.label);
  final String label;

  bool includes(IncidentHistoryEntry entry) => switch (this) {
    any => true,
    reviewed => entry.wasReviewed,
    unreviewed => !entry.wasReviewed,
  };
}

class IncidentCenterTab extends StatefulWidget {
  const IncidentCenterTab({
    super.key,
    required this.controller,
    this.notificationTargetHash,
    this.ownsHistory,
  });

  final AppController controller;
  final String? notificationTargetHash;
  final bool Function()? ownsHistory;

  @override
  State<IncidentCenterTab> createState() => _IncidentCenterTabState();
}

class _IncidentCenterTabState extends State<IncidentCenterTab>
    with WidgetsBindingObserver {
  _IncidentFilter filter = _IncidentFilter.all;
  _IncidentSourceFilter source = _IncidentSourceFilter.all;
  _IncidentTriageView view = _IncidentTriageView.needsReview;
  IncidentHistoryPeriod _historyPeriod = IncidentHistoryPeriod.all;
  _HistoryReview _historyReview = _HistoryReview.any;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  IncidentNotificationFocus? _notificationFocus;
  int _focusAttempt = 0;
  var _ruleEvidenceOwner = ForegroundRuleEvidenceOwner();

  IncidentShiftHandoffRoute? _handoff;
  GuestPowerReviewRoute? _guestPower;
  ModalRoute<dynamic>? _sourceRoute;
  int _incidentViewEpoch = 0;
  AppLockController? _handoffLock;
  void _retireIncidentReviews() {
    _incidentViewEpoch++;
    _handoff?.retire();
    _guestPower?.retire();
  }

  void _changeView(VoidCallback change) {
    _retireIncidentReviews();
    setState(change);
  }

  void _checkLock() {
    if (_handoffLock?.accessible == false) _retireIncidentReviews();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retireIncidentReviews();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = ModalRoute.of(context);
    if (!identical(source, _sourceRoute)) {
      _retireIncidentReviews();
      _sourceRoute = source;
    }
    final lock = AppLockScope.maybeOf(context);
    if (!identical(_handoffLock, lock)) {
      _retireIncidentReviews();
      _handoffLock?.removeListener(_checkLock);
      _handoffLock = lock;
      lock?.addListener(_checkLock);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final targetHash = widget.notificationTargetHash;
    if (targetHash != null) {
      unawaited(_resolveNotificationTarget(targetHash));
    }
  }

  @override
  void didUpdateWidget(covariant IncidentCenterTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller) ||
        oldWidget.ownsHistory?.call() == false ||
        widget.notificationTargetHash != oldWidget.notificationTargetHash) {
      _retireIncidentReviews();
    }
    if (!identical(widget.controller, oldWidget.controller)) {
      _ruleEvidenceOwner.dispose();
      _ruleEvidenceOwner = ForegroundRuleEvidenceOwner();
    }
    final targetHash = widget.notificationTargetHash;
    if (targetHash != oldWidget.notificationTargetHash ||
        widget.controller != oldWidget.controller) {
      if (_notificationFocus != null) view = _IncidentTriageView.needsReview;
      _cancelNotificationFocus();
      if (targetHash != null) {
        unawaited(_resolveNotificationTarget(targetHash));
      }
    }
  }

  void _cancelNotificationFocus() {
    _focusAttempt++;
    _notificationFocus = null;
  }

  Future<void> _resolveNotificationTarget(String targetHash) async {
    final attempt = ++_focusAttempt;
    final controller = widget.controller;
    final match = await controller.resolveIncidentNavigationTarget(targetHash);
    if (!mounted ||
        _focusAttempt != attempt ||
        widget.controller != controller ||
        match == null ||
        controller.incidentReviewSession != match.session) {
      return;
    }
    final records = controller.currentIncidentTriage.where(
      (record) =>
          identical(record.occurrenceToken, match.occurrence.occurrenceToken),
    );
    if (records.length != 1) return;
    _searchController.clear();
    _changeView(() {
      _query = '';
      filter = _IncidentFilter.all;
      source = _IncidentSourceFilter.all;
      view = records.single.isAcknowledged
          ? _IncidentTriageView.acknowledged
          : _IncidentTriageView.needsReview;
      _notificationFocus = match;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _handoffLock?.removeListener(_checkLock);
    _retireIncidentReviews();
    _ruleEvidenceOwner.dispose();
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasManualFilters =>
      filter != _IncidentFilter.all ||
      source != _IncidentSourceFilter.all ||
      _query.trim().isNotEmpty ||
      (view == _IncidentTriageView.history &&
          (_historyPeriod != IncidentHistoryPeriod.all ||
              _historyReview != _HistoryReview.any));

  void _clearFilters() {
    _searchController.clear();
    _changeView(() {
      _query = '';
      _cancelNotificationFocus();
      filter = _IncidentFilter.all;
      source = _IncidentSourceFilter.all;
      if (view == _IncidentTriageView.history) {
        _historyPeriod = IncidentHistoryPeriod.all;
        _historyReview = _HistoryReview.any;
      }
    });
  }

  void _selectView(_IncidentTriageView selection) {
    if (selection == view) return;
    _changeView(() {
      view = selection;
      _cancelNotificationFocus();
    });
  }

  bool _matches(CockpitIncident incident, [String? focused]) {
    if (focused != null && incident.key != focused) return false;
    if (filter == _IncidentFilter.critical &&
        incident.severity != CockpitIncidentSeverity.critical) {
      return false;
    }
    if (filter == _IncidentFilter.warning &&
        incident.severity != CockpitIncidentSeverity.warning) {
      return false;
    }
    if (source == _IncidentSourceFilter.nodes &&
        incident.source != CockpitIncidentSource.node) {
      return false;
    }
    if (source == _IncidentSourceFilter.tasks &&
        incident.source != CockpitIncidentSource.task) {
      return false;
    }
    if (source == _IncidentSourceFilter.rules &&
        incident.source != CockpitIncidentSource.rule) {
      return false;
    }
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return true;
    final text = [
      incident.title,
      incident.detail,
      incident.node ?? '',
      incident.taskTitle ?? '',
      incident.guestVmid?.toString() ?? '',
      incident.storageId ?? '',
      incident.sourceLabel,
    ].join(' ').toLowerCase();
    return text.contains(query);
  }

  List<IncidentTriageRecord> _visible(
    List<IncidentTriageRecord> records,
    String? focus,
  ) => records
      .where((record) => _matches(record.incident, focus))
      .toList(growable: false);

  List<IncidentHistoryEntry> _visibleHistory(
    List<IncidentHistoryEntry> entries,
    DateTime now,
  ) => entries
      .where(
        (entry) =>
            _historyPeriod.includes(entry.lastSeen, now: now) &&
            _historyReview.includes(entry) &&
            _matches(entry.incident),
      )
      .toList(growable: false);

  Widget? _guestPowerEntry(IncidentTriageRecord record) {
    if (widget.ownsHistory?.call() == false) return null;
    final app = widget.controller;
    final scope = app.incidentGuestPowerScope(record);
    if (scope == null) return null;
    final origin = ModalRoute.of(context),
        stamp = ForegroundRouteObserver.stampFor(origin);
    if (origin == null || stamp == null) return null;
    final epoch = _incidentViewEpoch,
        owns = widget.ownsHistory,
        lock = _handoffLock;
    bool ownerCurrent() =>
        mounted &&
        epoch == _incidentViewEpoch &&
        owns?.call() != false &&
        identical(app, widget.controller) &&
        identical(lock, _handoffLock) &&
        lock?.accessible != false &&
        identical(_sourceRoute, origin) &&
        origin.isActive &&
        identical(ForegroundRouteObserver.stampFor(origin), stamp) &&
        view ==
            (record.isAcknowledged
                ? _IncidentTriageView.acknowledged
                : _IncidentTriageView.needsReview) &&
        (WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed);

    Widget button(Object? exposure) => TextButton.icon(
      key: Key('incident-guest-power-${record.incident.key}'),
      icon: const Icon(Icons.history_rounded),
      label: const Text('Review nearby direct guest power workers'),
      onPressed: () async {
        if (_guestPower != null ||
            !ownerCurrent() ||
            !origin.isCurrent ||
            !identical(ForegroundRouteObserver.stampFor(origin), stamp) ||
            !identical(stamp.value, exposure)) {
          return;
        }
        final route = GuestPowerReviewRoute.fromIncident(
          app: app,
          lock: lock,
          incident: scope,
          sourceCurrent: ownerCurrent,
          origin: origin,
        );
        if (route == null) return;
        _guestPower = route;
        try {
          await Navigator.of(context).push<void>(route);
        } finally {
          if (identical(_guestPower, route)) _guestPower = null;
        }
      },
    );
    return ValueListenableBuilder(
      valueListenable: stamp,
      builder: (_, exposure, _) => button(exposure),
    );
  }

  Widget _handoffEntry(
    List<IncidentHistoryEntry> history,
    List<IncidentHistoryEntry> shown,
  ) {
    final app = widget.controller, session = app.incidentHistoryHandoffSession;
    final epoch = _incidentViewEpoch,
        ownsHistory = widget.ownsHistory,
        lock = _handoffLock;
    final all = history.length <= maxPersistedIncidentHistory
        ? List<IncidentHistoryEntry>.unmodifiable(history)
        : const <IncidentHistoryEntry>[];
    final filters = ShiftHistoryFilters(
      period: _historyPeriod,
      severity: switch (filter) {
        _IncidentFilter.all => null,
        _IncidentFilter.critical => CockpitIncidentSeverity.critical,
        _IncidentFilter.warning => CockpitIncidentSeverity.warning,
      },
      source: switch (source) {
        _IncidentSourceFilter.all => null,
        _IncidentSourceFilter.nodes => CockpitIncidentSource.node,
        _IncidentSourceFilter.tasks => CockpitIncidentSource.task,
        _IncidentSourceFilter.rules => CockpitIncidentSource.rule,
      },
      reviewed: switch (_historyReview) {
        _HistoryReview.any => null,
        _HistoryReview.reviewed => true,
        _HistoryReview.unreviewed => false,
      },
      textFilter: _query.trim().isNotEmpty,
    );
    bool current(DateTime now) =>
        mounted &&
        epoch == _incidentViewEpoch &&
        ownsHistory?.call() != false &&
        view == _IncidentTriageView.history &&
        identical(widget.controller, app) &&
        session != null &&
        app.incidentHistoryHandoffSession == session &&
        identical(lock, _handoffLock) &&
        lock?.accessible != false &&
        identical(history, app.incidentHistory) &&
        listEquals(all, history) &&
        listEquals(shown, _visibleHistory(history, now));
    final now = DateTime.now().toUtc();
    final eligible =
        session != null &&
        shown.isNotEmpty &&
        history.length <= maxPersistedIncidentHistory &&
        buildIncidentShiftHandoff(all, shown, filters, now) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          key: const Key('history-shift-handoff'),
          icon: const Icon(Icons.assignment_outlined),
          label: const Text('Prepare shift handoff'),
          onPressed: !eligible
              ? null
              : () async {
                  final prepared = DateTime.now().toUtc();
                  if (_handoff != null ||
                      !current(prepared) ||
                      ModalRoute.of(context)?.isCurrent != true ||
                      (WidgetsBinding.instance.lifecycleState != null &&
                          WidgetsBinding.instance.lifecycleState !=
                              AppLifecycleState.resumed)) {
                    return;
                  }
                  final text = buildIncidentShiftHandoff(
                    all,
                    shown,
                    filters,
                    prepared,
                  );
                  if (text == null) return;
                  var age = const Duration(minutes: 5);
                  final span = switch (filters.period) {
                    IncidentHistoryPeriod.all => null,
                    IncidentHistoryPeriod.day => const Duration(days: 1),
                    IncidentHistoryPeriod.week => const Duration(days: 7),
                  };
                  if (span != null) {
                    for (final e in shown) {
                      final left = e.lastSeen
                          .add(span)
                          .add(const Duration(microseconds: 1))
                          .difference(prepared);
                      if (left < age) age = left;
                    }
                  }
                  if (age <= Duration.zero) return;
                  final route = IncidentShiftHandoffRoute(
                    app: app,
                    lock: lock,
                    sourceCurrent: current,
                    report: text,
                    prepared: prepared,
                    maximumAge: age,
                  );
                  _handoff = route;
                  try {
                    await Navigator.of(context).push<void>(route);
                  } finally {
                    if (identical(_handoff, route)) _handoff = null;
                  }
                },
        ),
        if (!eligible)
          const Text(
            'A handoff needs an unlocked, validated connection and unambiguous saved observations.',
          ),
      ],
    );
  }

  Future<void> _acknowledgeVisible(
    BuildContext themedContext,
    List<IncidentTriageRecord> records,
    IncidentReviewSession session,
  ) async {
    if (widget.controller.incidentReviewSession != session || records.isEmpty) {
      return;
    }
    final approved = await showDialog<bool>(
      context: themedContext,
      builder: (dialogContext) => AlertDialog(
        title: Text('Acknowledge ${records.length} shown signals?'),
        content: const Text(
          'Only the currently filtered signals will be marked reviewed '
          'in this connection session. This does not dismiss alerts, '
          'repair resources or change any task outcomes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('incident-bulk-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Acknowledge shown'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    final changed = widget.controller.acknowledgeIncidents(
      records,
      expectedSession: session,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          changed > 0
              ? 'Acknowledged $changed signals for this session'
              : 'No signals changed. Review the current list to try again.',
        ),
      ),
    );
  }

  Object? _incidentTarget(
    AppController controller,
    CockpitIncident incident,
    ForegroundReadSession session,
  ) {
    final node = incident.node;
    if (node == null) return null;
    final upid = incident.taskUpid;
    if (upid != null) {
      final known =
          controller.tasks.any(
            (task) => task.node == node && task.upid == upid,
          ) ||
          controller.serverTasks.any(
            (task) => task.node == node && task.upid == upid,
          );
      return known ? (node: node, upid: upid) : null;
    }

    final inventory = controller.inventory;
    if (inventory == null ||
        !controller.isInventoryFresh ||
        controller.refreshing) {
      return null;
    }
    final vmid = incident.guestVmid;
    if (vmid != null) {
      final guest = _only(inventory.guests.where((row) => row.vmid == vmid));
      return guest?.node == node && guest?.kind == incident.guestKind
          ? guest
          : null;
    }
    final storageId = incident.storageId;
    if (storageId != null) {
      final storage = _only(
        controller.storages.where(
          (row) => row.node == node && row.id == storageId,
        ),
      );
      if (storage == null ||
          controller.storageHistorySession(
                profileId: session.connection.profileId,
                generation: session.connection.generation,
                storage: storage,
              ) !=
              session) {
        return null;
      }
      return storage;
    }
    return _only(inventory.nodes.where((row) => row.name == node));
  }

  T? _only<T>(Iterable<T> rows) {
    final matches = rows.take(2).toList(growable: false);
    return matches.length == 1 ? matches.single : null;
  }

  VoidCallback? _incidentDetailAction(
    AppController controller,
    IncidentTriageRecord record,
    ForegroundReadSession? session,
  ) {
    final token = record.occurrenceToken;
    if (session == null || token == null) return null;
    final incident = record.incident;
    final target = _incidentTarget(controller, incident, session);
    if (target == null) return null;
    return () {
      if (!mounted ||
          widget.controller != controller ||
          controller.incidentDetailSession != session) {
        return;
      }
      final currentRecord = _only(
        controller.currentIncidentTriage.where(
          (current) => identical(current.occurrenceToken, token),
        ),
      );
      if (currentRecord == null) return;
      final current = _incidentTarget(
        controller,
        currentRecord.incident,
        session,
      );
      if (target is ({String node, String upid})
          ? current != target
          : !identical(current, target)) {
        return;
      }
      final profileId = session.connection.profileId;
      final generation = session.connection.generation;
      final page = switch (target) {
        final Guest guest => GuestPage(
          controller: controller,
          guest: guest,
          profileId: profileId,
          generation: generation,
        ),
        final StoragePool storage => StoragePage(
          controller: controller,
          storage: storage,
          profileId: profileId,
          generation: generation,
        ),
        final Node node => NodePage(
          controller: controller,
          node: node,
          profileId: profileId,
          generation: generation,
        ),
        final ({String node, String upid}) task => TaskDetailsPage(
          controller: controller,
          entrySession: session,
          node: task.node,
          upid: task.upid,
          title: incident.taskTitle ?? incident.title,
        ),
        _ => null,
      };
      if (page == null) return;
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    };
  }

  @override
  Widget build(BuildContext context) => WatchBriefTheme(
    child: Builder(
      builder: (context) => Material(
        key: const Key('incident-brief-canvas'),
        color: WatchBriefPalette.of(context).canvas,
        child: _buildInbox(context),
      ),
    ),
  );

  Widget _buildInbox(BuildContext context) {
    final colors = WatchBriefPalette.of(context);
    final controller = widget.controller;
    final detailSession = controller.incidentDetailSession;
    final renderingReviewSession = controller.incidentReviewSession;
    final profileId = controller.active?.id;
    final generation = controller.connectionGeneration;
    final incidents = controller.incidents;
    final incidentNodeContexts = buildCurrentIncidentNodeContexts(incidents);
    final current = controller.currentIncidentTriage;
    final focus = _notificationFocus;
    final focusedIncidentKey =
        focus != null &&
            renderingReviewSession == focus.session &&
            current.any(
              (record) => identical(
                record.occurrenceToken,
                focus.occurrence.occurrenceToken,
              ),
            )
        ? focus.occurrence.incident.key
        : null;
    if (focus != null && focusedIncidentKey == null) {
      _notificationFocus = null;
      view = _IncidentTriageView.needsReview;
    }
    final hasActiveFilters = focusedIncidentKey != null || _hasManualFilters;
    final earlier = controller.earlierIncidentTriage;
    final needsReview = current
        .where((record) => !record.isAcknowledged)
        .toList();
    final acknowledged = current
        .where((record) => record.isAcknowledged)
        .toList();
    final history = controller.incidentHistory;
    final selected = view == _IncidentTriageView.history
        ? const <IncidentTriageRecord>[]
        : _visible(switch (view) {
            _IncidentTriageView.needsReview => needsReview,
            _IncidentTriageView.acknowledged => acknowledged,
            _IncidentTriageView.earlier => earlier,
            _IncidentTriageView.history => const <IncidentTriageRecord>[],
          }, focusedIncidentKey);
    final selectedHistory = view == _IncidentTriageView.history
        ? _visibleHistory(history, DateTime.now())
        : const <IncidentHistoryEntry>[];
    final hasSelected = view == _IncidentTriageView.history
        ? selectedHistory.isNotEmpty
        : selected.isNotEmpty;
    final stale =
        controller.active != null &&
        (!controller.isInventoryFresh ||
            controller.deviceNetworkState == DeviceNetworkState.unavailable);
    final taskCoverageIncomplete = controller.serverTaskMessage != null;
    final reviewCount = watchBriefReviewCount(controller, needsReview.length);
    final otherCoverageIncomplete =
        controller.refreshing ||
        controller.inventoryWarning != null ||
        controller.storageMessage != null ||
        (controller.inventory?.malformedGuestRecords ?? 0) > 0;
    final filterSummary = [
      switch (filter) {
        _IncidentFilter.all => 'All severities',
        _IncidentFilter.critical => 'Critical',
        _IncidentFilter.warning => 'Warnings',
      },
      switch (source) {
        _IncidentSourceFilter.all => 'All sources',
        _IncidentSourceFilter.nodes => 'Node signals',
        _IncidentSourceFilter.tasks => 'Task signals',
        _IncidentSourceFilter.rules => 'Rule signals',
      },
      if (view == _IncidentTriageView.history &&
          _historyPeriod != IncidentHistoryPeriod.all)
        'Last observed: ${_historyPeriod.label}',
      if (view == _IncidentTriageView.history &&
          _historyReview != _HistoryReview.any)
        'Review status: ${_historyReview.label}',
    ].join(' • ');

    // Both controls operate on this History view's saved occurrence summaries.
    void changeHistoryFilter(VoidCallback change) {
      if (!mounted ||
          !identical(widget.controller, controller) ||
          controller.active?.id != profileId ||
          controller.connectionGeneration != generation ||
          view != _IncidentTriageView.history) {
        return;
      }
      _changeView(() {
        change();
        _cancelNotificationFocus();
      });
    }

    return RefreshIndicator(
      onRefresh: controller.refreshManually,
      child: ListView(
        key: const Key('incident-inbox-list'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
        children: [
          Text(
            controller.active == null
                ? 'LOCAL REVIEW'
                : '${controller.active!.name} / LOCAL REVIEW',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: colors.muted,
              letterSpacing: 1,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Incident inbox',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: colors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              Badge.count(
                count: controller.thresholdAlertRules.length,
                isLabelVisible: controller.thresholdAlertRules.isNotEmpty,
                child: IconButton(
                  key: const Key('manage-threshold-rules'),
                  tooltip: 'Manage threshold rules',
                  onPressed: controller.active == null
                      ? null
                      : () {
                          final profileId = controller.active!.id;
                          final owner = _ruleEvidenceOwner;
                          final generation = controller.connectionGeneration;
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => ForegroundThresholdAlertRulesPage(
                                controller: controller,
                                profileId: profileId,
                                generation: generation,
                                evidenceParent: owner,
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.tune_rounded),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                key: const Key('incident-evidence-help'),
                tooltip: 'About incident evidence',
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    scrollable: true,
                    title: const Text('About incident evidence'),
                    content: const Text(
                      'Current incidents come from the unlocked foreground session. '
                      'Acknowledgement changes only your local review state, not server '
                      'health or task outcomes. Earlier is session-only; History keeps up '
                      'to $maxPersistedIncidentHistory profile-scoped occurrence summaries '
                      'on this device. When the same live incident also matches opaque '
                      'scheduled Android evidence, History records only that observation '
                      'time. Task UPIDs and task logs are never stored in History. '
                      'Current cross-source signals that share one exact node may show '
                      'a bounded related-signal hint; that is context only and never a '
                      'causality claim. Saved and scheduled evidence is context, not '
                      'recovery proof or continuous monitoring.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
                icon: const Icon(Icons.help_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Local review only; not continuous monitoring.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (focusedIncidentKey != null) ...[
            const SizedBox(height: 12),
            MessageCard(
              key: const Key('notification-target-focus'),
              title: 'Notification target',
              icon: Icons.my_location_rounded,
              text:
                  'Showing only the current incident matched by the opaque '
                  'notification target. Resource details still require the '
                  'current live profile/session checks.',
              action: TextButton(
                key: const Key('notification-target-clear'),
                onPressed: _clearFilters,
                child: const Text('Show all'),
              ),
            ),
          ],
          const SizedBox(height: 14),
          _ReviewBrief(
            key: const Key('incident-review-brief'),
            count: reviewCount,
            incidents: incidents,
          ),
          if (stale) ...[
            const SizedBox(height: 14),
            const MessageCard(
              key: Key('incident-stale-warning'),
              tone: MessageTone.warning,
              text:
                  'INCIDENT DATA MAY BE STALE • Retained incidents are not '
                  'resolved while live inventory is unavailable. Refresh a '
                  'clean authenticated connection to confirm recovery.',
            ),
          ],
          if (otherCoverageIncomplete) ...[
            const SizedBox(height: 10),
            MessageCard(
              key: const Key('incident-incomplete-review-evidence'),
              tone: MessageTone.warning,
              text: controller.refreshing
                  ? 'Refresh in progress. Visible signals may be from the previous observation.'
                  : 'Incident coverage is partial. Some inventory or storage evidence is unavailable.',
            ),
          ],
          if (taskCoverageIncomplete) ...[
            const SizedBox(height: 10),
            MessageCard(
              key: const Key('incident-task-coverage-warning'),
              tone: MessageTone.warning,
              text:
                  'Task incident coverage is incomplete. '
                  '${controller.serverTaskMessage}',
            ),
          ],
          const SizedBox(height: 18),
          Wrap(
            key: const Key('incident-triage-view'),
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text(
                  reviewCount == null
                      ? 'Needs review'
                      : 'Needs review ($reviewCount)',
                ),
                selected: view == _IncidentTriageView.needsReview,
                onSelected: (_) => _selectView(_IncidentTriageView.needsReview),
              ),
              ChoiceChip(
                label: Text('Acknowledged (${acknowledged.length})'),
                selected: view == _IncidentTriageView.acknowledged,
                onSelected: (_) =>
                    _selectView(_IncidentTriageView.acknowledged),
              ),
              ChoiceChip(
                label: Text('Earlier (${earlier.length})'),
                selected: view == _IncidentTriageView.earlier,
                onSelected: (_) => _selectView(_IncidentTriageView.earlier),
              ),
              ChoiceChip(
                key: const Key('incident-history-view'),
                label: Text('History (${history.length})'),
                selected: view == _IncidentTriageView.history,
                onSelected: (_) => _selectView(_IncidentTriageView.history),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('incident-search'),
            controller: _searchController,
            onChanged: (value) => _changeView(() {
              _cancelNotificationFocus();
              _query = value;
            }),
            textInputAction: TextInputAction.search,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Search incidents',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      key: const Key('incident-clear-search'),
                      tooltip: 'Clear incident search',
                      onPressed: () {
                        _searchController.clear();
                        _changeView(() => _query = '');
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
          ExpansionTile(
            key: const Key('incident-refine-filters'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: const Text('Refine results'),
            onExpansionChanged: (expanded) {
              if (expanded) FocusScope.of(context).unfocus();
            },
            subtitle: Text(filterSummary),
            leading: const Icon(Icons.filter_alt_outlined),
            children: [
              const SectionHeading(title: 'Severity'),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: filter == _IncidentFilter.all,
                      onSelected: (_) =>
                          _changeView(() => filter = _IncidentFilter.all),
                    ),
                    ChoiceChip(
                      label: const Text('Critical'),
                      selected: filter == _IncidentFilter.critical,
                      onSelected: (_) =>
                          _changeView(() => filter = _IncidentFilter.critical),
                    ),
                    ChoiceChip(
                      label: const Text('Warnings'),
                      selected: filter == _IncidentFilter.warning,
                      onSelected: (_) =>
                          _changeView(() => filter = _IncidentFilter.warning),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const SectionHeading(title: 'Signal source'),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  key: const Key('incident-source-filter'),
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All sources'),
                      selected: source == _IncidentSourceFilter.all,
                      onSelected: (_) =>
                          _changeView(() => source = _IncidentSourceFilter.all),
                    ),
                    ChoiceChip(
                      label: const Text('Nodes'),
                      selected: source == _IncidentSourceFilter.nodes,
                      onSelected: (_) => _changeView(
                        () => source = _IncidentSourceFilter.nodes,
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('Tasks'),
                      selected: source == _IncidentSourceFilter.tasks,
                      onSelected: (_) => _changeView(
                        () => source = _IncidentSourceFilter.tasks,
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('Rules'),
                      selected: source == _IncidentSourceFilter.rules,
                      onSelected: (_) => _changeView(
                        () => source = _IncidentSourceFilter.rules,
                      ),
                    ),
                  ],
                ),
              ),
              if (view == _IncidentTriageView.history && profileId != null) ...[
                const SizedBox(height: 12),
                _HistoryChoiceGroup<IncidentHistoryPeriod>(
                  title: 'Last observed',
                  keyPrefix: 'incident-history-period',
                  choices: IncidentHistoryPeriod.values,
                  label: (period) => period.label,
                  selected: _historyPeriod,
                  onChanged: (period) =>
                      changeHistoryFilter(() => _historyPeriod = period),
                ),
                const SizedBox(height: 12),
                _HistoryChoiceGroup<_HistoryReview>(
                  title: 'Review status',
                  keyPrefix: 'incident-history-review',
                  choices: _HistoryReview.values,
                  label: (review) => review.label,
                  selected: _historyReview,
                  onChanged: (review) =>
                      changeHistoryFilter(() => _historyReview = review),
                ),
              ],
            ],
          ),
          if (hasSelected) ...[
            const SizedBox(height: 8),
            _ResultHeading(
              title: switch (view) {
                _IncidentTriageView.needsReview => '01 / CURRENT SIGNALS',
                _IncidentTriageView.acknowledged => '01 / ACKNOWLEDGED',
                _IncidentTriageView.earlier => '01 / EARLIER THIS SESSION',
                _IncidentTriageView.history => '01 / SAVED HISTORY',
              },
              trailing:
                  '${view == _IncidentTriageView.history ? selectedHistory.length : selected.length} SHOWN',
            ),
          ],
          if (view == _IncidentTriageView.history && hasSelected)
            _handoffEntry(history, selectedHistory),
          if (hasActiveFilters && hasSelected && focusedIncidentKey == null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('incident-reset-filters'),
                onPressed: _clearFilters,
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Reset filters'),
              ),
            ),
          if (view == _IncidentTriageView.needsReview &&
              selected.isNotEmpty &&
              renderingReviewSession != null) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const Key('incident-bulk-acknowledge'),
                onPressed: () => _acknowledgeVisible(
                  context,
                  selected,
                  renderingReviewSession,
                ),
                icon: const Icon(Icons.done_all_rounded),
                label: Text('Acknowledge shown (${selected.length})'),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (controller.active == null)
            const EmptyState(
              icon: Icons.notifications_off_outlined,
              title: 'No active connection',
              body: 'Open a connection to evaluate foreground incidents.',
            )
          else if (!hasSelected && hasActiveFilters)
            EmptyState(
              icon: Icons.filter_alt_off_outlined,
              title: focusedIncidentKey == null
                  ? 'No matching signals'
                  : 'Notification signal is not in this view',
              body: focusedIncidentKey == null
                  ? view == _IncidentTriageView.history
                        ? 'Try a different search, severity, source, last-observed period or review status. '
                              'The saved history count has not changed.'
                        : 'Try a different search, severity or source. '
                              'The unfiltered incident count has not changed.'
                  : 'Choose Show all to return to the full list.',
              action: focusedIncidentKey != null
                  ? null
                  : TextButton(
                      key: const Key('incident-reset-filters'),
                      onPressed: _clearFilters,
                      child: const Text('Reset filters'),
                    ),
            )
          else if (!hasSelected && view == _IncidentTriageView.earlier)
            const EmptyState(
              icon: Icons.history_rounded,
              title: 'No earlier signals',
              body:
                  'Only signals that disappear after a complete foreground '
                  'refresh appear here. This is not a recovery certificate.',
            )
          else if (!hasSelected && view == _IncidentTriageView.history)
            const EmptyState(
              icon: Icons.history_toggle_off_rounded,
              title: 'No saved history',
              body:
                  'A bounded on-device history appears after this profile '
                  'observes incidents. It never replaces live health checks.',
            )
          else if (!hasSelected && view == _IncidentTriageView.acknowledged)
            const EmptyState(
              icon: Icons.done_all_rounded,
              title: 'Nothing acknowledged',
              body: 'Use Acknowledge on a signal to mark it reviewed locally.',
            )
          else if (!hasSelected &&
              incidents.isNotEmpty &&
              view != _IncidentTriageView.history)
            EmptyState(
              icon: Icons.filter_alt_off_outlined,
              title: 'No signals in this view',
              body: 'Choose another triage view or severity to see incidents.',
              action: TextButton(
                onPressed: () => _changeView(() {
                  filter = _IncidentFilter.all;
                  view = _IncidentTriageView.needsReview;
                }),
                child: const Text('Show needs review'),
              ),
            )
          else if (view == _IncidentTriageView.history)
            for (final entry in selectedHistory) ...[
              _IncidentHistoryCard(entry: entry),
              const SizedBox(height: 10),
            ]
          else if (incidents.isEmpty && reviewCount == null)
            EmptyState(
              icon: Icons.help_outline_rounded,
              title: 'Health cannot be confirmed',
              body:
                  'No retained incidents are visible, but one or more live '
                  'sources are unavailable or incomplete.',
              action: FilledButton.tonalIcon(
                onPressed: controller.canRefreshManually
                    ? controller.refreshManually
                    : null,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh'),
              ),
            )
          else if (incidents.isEmpty)
            const EmptyState(
              icon: Icons.inbox_outlined,
              title: 'No current incidents',
              body:
                  'The current foreground inventory and visible recent task '
                  'history contain no node-state problems or failed tasks.',
            )
          else
            for (final record in selected) ...[
              if (record.isCurrent)
                _IncidentCard(
                  incident: record.incident,
                  nodeContext: incidentNodeContexts[record.incident.key],
                  acknowledged: record.isAcknowledged,
                  onTap: _incidentDetailAction(
                    controller,
                    record,
                    detailSession,
                  ),
                  guestPower: _guestPowerEntry(record),
                  onTimeline: controller.canReviewIncidentNodeTimeline(record)
                      ? () => openIncidentNodeTimeline(
                          context,
                          controller,
                          record,
                        )
                      : null,
                  onAcknowledge: renderingReviewSession == null
                      ? null
                      : () => controller.setIncidentAcknowledged(
                          record,
                          !record.isAcknowledged,
                          expectedSession: renderingReviewSession,
                        ),
                )
              else
                _EarlierIncidentCard(record: record),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}

class _HistoryChoiceGroup<T extends Enum> extends StatelessWidget {
  const _HistoryChoiceGroup({
    required this.title,
    required this.keyPrefix,
    required this.choices,
    required this.label,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final String keyPrefix;
  final List<T> choices;
  final String Function(T) label;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeading(title: title),
      const SizedBox(height: 8),
      Wrap(
        key: ValueKey(keyPrefix),
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final choice in choices)
            ChoiceChip(
              key: ValueKey('$keyPrefix-${choice.name}'),
              label: Text(label(choice)),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              selected: selected == choice,
              onSelected: (_) {
                if (selected != choice) onChanged(choice);
              },
            ),
        ],
      ),
    ],
  );
}

class _IncidentHistoryCard extends StatelessWidget {
  const _IncidentHistoryCard({required this.entry});

  final IncidentHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final colors = WatchBriefPalette.of(context);
    final color = colors.attention;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.line),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        title: Text(
          entry.title,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.severity.name.toUpperCase(),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(entry.detail),
              const SizedBox(height: 6),
              Text(
                entry.lifecycleLabel,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (entry.scheduledObservedAt != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Also observed by scheduled Android monitoring '
                  '${formatAge(entry.scheduledObservedAt!)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 4),
              Text(
                'Last observed ${formatAge(entry.lastSeen)} • '
                '${entry.wasReviewed ? 'Reviewed in a prior session' : 'Not reviewed'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewBrief extends StatelessWidget {
  const _ReviewBrief({super.key, required this.count, required this.incidents});

  final int? count;
  final List<CockpitIncident> incidents;

  @override
  Widget build(BuildContext context) {
    final colors = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    final critical = incidents
        .where(
          (incident) => incident.severity == CockpitIncidentSeverity.critical,
        )
        .length;
    final n = count;
    final warnings = incidents.length - critical;
    final hasSignals = incidents.isNotEmpty;
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            n == null ? 'Review count unavailable' : 'Needs review',
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Local queue, not cluster health.',
          style: text.bodyMedium?.copyWith(color: colors.muted),
        ),
        if (hasSignals) ...[
          const SizedBox(height: 4),
          Text(
            'Unfiltered observations: $critical critical · $warnings ${warnings == 1 ? 'warning' : 'warnings'}',
            style: text.bodySmall?.copyWith(color: colors.muted),
          ),
        ],
      ],
    );
    final number = n == null
        ? null
        : Text(
            '$n',
            style: text.displaySmall?.copyWith(
              color: colors.ink,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: n != null && n > 0 ? colors.attentionSurface : colors.surface,
        border: Border.all(color: colors.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 12, 14, 12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(
                width: 4,
                color: n != null && n > 0 ? colors.attention : colors.muted,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              start: 14,
              top: 2,
              bottom: 2,
            ),
            child: LayoutBuilder(
              builder: (context, bounds) {
                if (number == null) return copy;
                if (bounds.maxWidth < 220 ||
                    MediaQuery.textScalerOf(context).scale(14) > 21) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [number, copy],
                  );
                }
                return Row(
                  children: [
                    number,
                    const SizedBox(width: 14),
                    Expanded(child: copy),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultHeading extends StatelessWidget {
  const _ResultHeading({required this.title, required this.trailing});

  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: WatchBriefPalette.of(context).muted,
      fontWeight: FontWeight.w700,
      letterSpacing: .8,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 10,
          children: [
            Semantics(header: true, child: Text(title, style: style)),
            Text(trailing, style: style),
          ],
        ),
        const SizedBox(height: 6),
        const Divider(height: 1),
      ],
    );
  }
}

class _IncidentCard extends StatelessWidget {
  const _IncidentCard({
    required this.incident,
    required this.onTap,
    required this.onAcknowledge,
    required this.onTimeline,
    this.guestPower,
    required this.acknowledged,
    this.nodeContext,
  });

  final CockpitIncident incident;
  final VoidCallback? onTap;
  final VoidCallback? onAcknowledge;
  final VoidCallback? onTimeline;
  final Widget? guestPower;
  final bool acknowledged;
  final IncidentNodeContext? nodeContext;

  @override
  Widget build(BuildContext context) {
    final colors = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    final observed = incident.observedAt;
    final age =
        observed.millisecondsSinceEpoch <= 0 || observed.isAfter(DateTime.now())
        ? 'Observation time unavailable'
        : formatAge(observed);
    final detailLabel = switch (incident.source) {
      CockpitIncidentSource.task => 'View task details',
      CockpitIncidentSource.node => 'View node details',
      CockpitIncidentSource.rule =>
        incident.guestVmid != null
            ? 'View guest details'
            : incident.storageId != null
            ? 'View storage details'
            : 'View node details',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    incident.severityLabel.toUpperCase(),
                    style: text.labelMedium?.copyWith(
                      color: colors.attention,
                      fontWeight: FontWeight.w800,
                      letterSpacing: .6,
                    ),
                  ),
                  Text(
                    age,
                    style: text.bodySmall?.copyWith(color: colors.muted),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                incident.title,
                style: text.titleLarge?.copyWith(
                  color: colors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${incident.sourceLabel} · ${incident.detail}',
                  style: text.bodyMedium?.copyWith(color: colors.muted),
                ),
                if (nodeContext != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '${nodeContext!.relatedCount} related current '
                    '${nodeContext!.relatedCount == 1 ? "signal" : "signals"} '
                    'on ${nodeContext!.node} • ${nodeContext!.sourceSummary}. '
                    'Shared node is context only; it does not prove causality.',
                    key: Key('incident-related-${incident.key}'),
                    style: text.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (onTap != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    detailLabel,
                    style: text.labelLarge?.copyWith(
                      color: colors.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
          onTap: onTap,
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text('Acknowledgement is local.', style: text.bodySmall),
            ?guestPower,
            if (onTimeline != null)
              TextButton.icon(
                key: Key('incident-timeline-${incident.key}'),
                onPressed: onTimeline,
                style: TextButton.styleFrom(foregroundColor: colors.link),
                icon: const Icon(Icons.timeline_rounded),
                label: const Text('Review node timeline'),
              ),
            TextButton.icon(
              key: Key('incident-triage-action-${incident.key}'),
              onPressed: onAcknowledge,
              style: TextButton.styleFrom(foregroundColor: colors.link),
              icon: Icon(
                acknowledged ? Icons.undo_rounded : Icons.done_all_rounded,
              ),
              label: Text(acknowledged ? 'Mark as unreviewed' : 'Acknowledge'),
            ),
          ],
        ),
        const Divider(height: 1),
      ],
    );
  }
}

class _EarlierIncidentCard extends StatelessWidget {
  const _EarlierIncidentCard({required this.record});

  final IncidentTriageRecord record;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.history_rounded),
      title: Text(record.incident.title),
      subtitle: Text(
        '${record.departureLabel}\n'
        'Last observed ${formatAge(record.lastSeen)} • '
        '${record.isAcknowledged ? 'Acknowledged' : 'Not acknowledged'}',
      ),
      isThreeLine: true,
    ),
  );
}
