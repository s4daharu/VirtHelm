import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/device_connectivity.dart';
import '../core/incident_center.dart';
import '../core/incident_history.dart';
import '../core/incident_triage.dart';
import '../core/models.dart';
import 'alert_rules_page.dart';
import 'components.dart';
import 'guest_page.dart';
import 'node_page.dart';
import 'storage_page.dart';
import 'task_details_page.dart';
import 'theme.dart';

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
  });

  final AppController controller;
  final String? notificationTargetHash;

  @override
  State<IncidentCenterTab> createState() => _IncidentCenterTabState();
}

class _IncidentCenterTabState extends State<IncidentCenterTab> {
  _IncidentFilter filter = _IncidentFilter.all;
  _IncidentSourceFilter source = _IncidentSourceFilter.all;
  _IncidentTriageView view = _IncidentTriageView.needsReview;
  IncidentHistoryPeriod _historyPeriod = IncidentHistoryPeriod.all;
  _HistoryReview _historyReview = _HistoryReview.any;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  IncidentNotificationFocus? _notificationFocus;
  int _focusAttempt = 0;

  @override
  void initState() {
    super.initState();
    final targetHash = widget.notificationTargetHash;
    if (targetHash != null) {
      unawaited(_resolveNotificationTarget(targetHash));
    }
  }

  @override
  void didUpdateWidget(covariant IncidentCenterTab oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    setState(() {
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
    setState(() {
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
    setState(() {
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

  Future<void> _acknowledgeVisible(
    List<IncidentTriageRecord> records,
    IncidentReviewSession session,
  ) async {
    if (widget.controller.incidentReviewSession != session || records.isEmpty) {
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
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
  Widget build(BuildContext context) {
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
      setState(() {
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
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 30),
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Incident inbox',
                    style: Theme.of(context).textTheme.headlineSmall,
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
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => ForegroundThresholdAlertRulesPage(
                                controller: controller,
                                profileId: profileId,
                                generation: controller.connectionGeneration,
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
          if (incidents.isNotEmpty) ...[
            const SizedBox(height: 14),
            _IncidentSeveritySummary(incidents: incidents),
          ],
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
                label: Text('Needs review (${needsReview.length})'),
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
            onChanged: (value) => setState(() {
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
                        setState(() => _query = '');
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
                          setState(() => filter = _IncidentFilter.all),
                    ),
                    ChoiceChip(
                      label: const Text('Critical'),
                      selected: filter == _IncidentFilter.critical,
                      onSelected: (_) =>
                          setState(() => filter = _IncidentFilter.critical),
                    ),
                    ChoiceChip(
                      label: const Text('Warnings'),
                      selected: filter == _IncidentFilter.warning,
                      onSelected: (_) =>
                          setState(() => filter = _IncidentFilter.warning),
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
                          setState(() => source = _IncidentSourceFilter.all),
                    ),
                    ChoiceChip(
                      label: const Text('Nodes'),
                      selected: source == _IncidentSourceFilter.nodes,
                      onSelected: (_) =>
                          setState(() => source = _IncidentSourceFilter.nodes),
                    ),
                    ChoiceChip(
                      label: const Text('Tasks'),
                      selected: source == _IncidentSourceFilter.tasks,
                      onSelected: (_) =>
                          setState(() => source = _IncidentSourceFilter.tasks),
                    ),
                    ChoiceChip(
                      label: const Text('Rules'),
                      selected: source == _IncidentSourceFilter.rules,
                      onSelected: (_) =>
                          setState(() => source = _IncidentSourceFilter.rules),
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
            SectionHeading(
              title: switch (view) {
                _IncidentTriageView.needsReview => 'Needs review',
                _IncidentTriageView.acknowledged => 'Acknowledged',
                _IncidentTriageView.earlier => 'Earlier this session',
                _IncidentTriageView.history => 'Saved history',
              },
              trailing:
                  '${view == _IncidentTriageView.history ? selectedHistory.length : selected.length} SHOWN',
            ),
          ],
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
                onPressed: () =>
                    _acknowledgeVisible(selected, renderingReviewSession),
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
                onPressed: () => setState(() {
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
          else if (incidents.isEmpty && (stale || taskCoverageIncomplete))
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
              icon: Icons.check_circle_outline_rounded,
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
    final scheme = Theme.of(context).colorScheme;
    final color = entry.severity == CockpitIncidentSeverity.critical
        ? scheme.error
        : scheme.tertiary;
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.12),
          foregroundColor: color,
          child: const Icon(Icons.history_rounded),
        ),
        title: Text(
          entry.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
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
              Text(entry.detail, maxLines: 4, overflow: TextOverflow.ellipsis),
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

class _IncidentSeveritySummary extends StatelessWidget {
  const _IncidentSeveritySummary({required this.incidents});

  final List<CockpitIncident> incidents;

  @override
  Widget build(BuildContext context) {
    final status =
        Theme.of(context).extension<VirtHelmStatusColors>() ??
        const VirtHelmStatusColors(
          positive: Color(0xFF087A64),
          warning: Color(0xFF9A5A12),
          error: Color(0xFFB3261E),
          neutral: Color(0xFF5F6368),
        );
    final critical = incidents
        .where(
          (incident) => incident.severity == CockpitIncidentSeverity.critical,
        )
        .length;
    final warning = incidents
        .where(
          (incident) => incident.severity == CockpitIncidentSeverity.warning,
        )
        .length;
    final tiles = [
      _IncidentSummaryTile(
        label: 'Critical',
        count: critical,
        color: status.error,
        icon: Icons.error_rounded,
      ),
      _IncidentSummaryTile(
        label: 'Warnings',
        count: warning,
        color: status.warning,
        icon: Icons.warning_amber_rounded,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(12);
        final stack = scale >= 20 && constraints.maxWidth < 360;
        if (stack) {
          return Column(
            children: [tiles.first, const SizedBox(height: 8), tiles.last],
          );
        }
        return Row(
          children: [
            Expanded(child: tiles.first),
            const SizedBox(width: 8),
            Expanded(child: tiles.last),
          ],
        );
      },
    );
  }
}

class _IncidentSummaryTile extends StatelessWidget {
  const _IncidentSummaryTile({
    required this.label,
    required this.count,
    required this.color,
    required this.icon,
  });

  final String label;
  final int count;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.09),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: color.withValues(alpha: 0.18)),
    ),
    child: Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$count',
                style: TextStyle(
                  color: color,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _IncidentCard extends StatelessWidget {
  const _IncidentCard({
    required this.incident,
    required this.onTap,
    required this.onAcknowledge,
    required this.acknowledged,
    this.nodeContext,
  });

  final CockpitIncident incident;
  final VoidCallback? onTap;
  final VoidCallback? onAcknowledge;
  final bool acknowledged;
  final IncidentNodeContext? nodeContext;

  @override
  Widget build(BuildContext context) {
    final critical = incident.severity == CockpitIncidentSeverity.critical;
    final scheme = Theme.of(context).colorScheme;
    final color = critical ? scheme.error : scheme.tertiary;
    return Card(
      child: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
            leading: CircleAvatar(
              backgroundColor: color.withValues(alpha: 0.14),
              foregroundColor: color,
              child: Icon(switch (incident.source) {
                CockpitIncidentSource.node => Icons.dns_outlined,
                CockpitIncidentSource.task => Icons.error_outline_rounded,
                CockpitIncidentSource.rule => Icons.speed_outlined,
              }),
            ),
            title: Text(
              incident.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    incident.severityLabel.toUpperCase(),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${incident.detail}\n'
                    '${incident.sourceLabel} • ${formatAge(incident.observedAt)}',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (nodeContext != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '${nodeContext!.relatedCount} related current '
                      '${nodeContext!.relatedCount == 1 ? "signal" : "signals"} '
                      'on ${nodeContext!.node} • ${nodeContext!.sourceSummary}. '
                      'Shared node is context only; it does not prove causality.',
                      key: Key('incident-related-${incident.key}'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            trailing: onTap == null
                ? null
                : Icon(Icons.chevron_right_rounded, color: color),
            onTap: onTap,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12, bottom: 8),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: Key('incident-triage-action-${incident.key}'),
                onPressed: onAcknowledge,
                icon: Icon(
                  acknowledged ? Icons.undo_rounded : Icons.done_all_rounded,
                ),
                label: Text(
                  acknowledged ? 'Mark as unreviewed' : 'Acknowledge',
                ),
              ),
            ),
          ),
        ],
      ),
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
