import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/backup_task_followup.dart';
import '../core/models.dart';
import '../core/task_audit.dart';
import '../core/task_clue_review.dart';
import '../core/task_insight_text.dart';
import '../core/task_insights.dart';
import '../core/task_log_find.dart';
import 'components.dart';
import 'task_temporal_context_page.dart';
import 'task_current_guest_page.dart';
import 'task_log_find_page.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';

/// Task logs are fetched on demand per page; nothing is persisted.
class TaskDetailsPage extends StatefulWidget {
  const TaskDetailsPage({
    super.key,
    required this.controller,
    required this.entrySession,
    required this.node,
    required this.upid,
    required this.title,
    this.backupFollowup,
  });

  final AppController controller;
  final ForegroundReadSession entrySession;
  final String node;
  final String upid;
  final String title;
  final ({
    BackupTaskFollowupScope scope,
    ObservedBackupWorker worker,
    ModalRoute<void> route,
  })?
  backupFollowup;

  @override
  State<TaskDetailsPage> createState() => _TaskDetailsPageState();
}

class _TaskDetailsPageState extends State<TaskDetailsPage> {
  static const _pageSize = taskInsightPageSize;
  static const _limit = taskInsightLogLimit;

  ForegroundReadSession? _session;
  Future<TaskInspection?>? _inspection;
  int _pageStart = 0;
  int _inspectionRevision = 0;

  TaskLogFindLease? _findLease;
  TaskCurrentGuestLease? _currentGuestLease;
  bool _findOwnerLost = false;

  // Reuse the same exact node + UPID admission as inspectTask. A task leaving
  // both rosters invalidates this read for Find even if restored before paint.
  bool get _knownFindOwner =>
      widget.controller.tasks.any(
        (t) => t.node == widget.node && t.upid == widget.upid,
      ) ||
      widget.controller.serverTasks.any(
        (t) => t.node == widget.node && t.upid == widget.upid,
      );

  bool get _current {
    final sessionCurrent =
        _session != null && widget.controller.taskInspectionSession == _session;
    if (!sessionCurrent) return false;
    final backup = widget.backupFollowup;
    return backup == null ||
        (backup.route.isActive &&
            backup.scope.session == _session &&
            widget.controller.currentBackupFollowupTask(
                  backup.scope,
                  backup.worker,
                ) ==
                (node: widget.node, upid: widget.upid));
  }

  void _openInspection() {
    _findLease?.retire();
    _currentGuestLease?.retire();
    _inspectionRevision++;
    final entrySession = widget.entrySession;
    _session = widget.controller.taskInspectionSession == entrySession
        ? entrySession
        : null;
    _pageStart = 0;
    _findOwnerLost = !_current || !_knownFindOwner;
    _inspection = _current ? _readPage(0) : null;
  }

  void _discardExpiredInspection() {
    if (!_findOwnerLost && (!_current || !_knownFindOwner)) {
      _findOwnerLost = true;
      _findLease?.retire();
      _currentGuestLease?.retire();
    }
    if (_session == null || _current) return;
    setState(() {
      _findLease?.retire();
      _currentGuestLease?.retire();
      _inspectionRevision++;
      _session = null;
      _inspection = null;
      _pageStart = 0;
    });
  }

  Object _identity(TaskDetailsPage page) =>
      (page.entrySession, page.node, page.upid, page.backupFollowup);

  Future<TaskInspection?> _readPage(int start) {
    if (!_current) return Future<TaskInspection?>.value();
    final backup = widget.backupFollowup;
    if (backup != null) {
      return widget.controller.inspectBackupFollowupTask(
        backup.scope,
        backup.worker,
        reviewOpen: () =>
            mounted && widget.backupFollowup == backup && _current,
        logStart: start,
      );
    }
    return widget.controller.inspectTask(
      profileId: widget.entrySession.connection.profileId,
      generation: widget.entrySession.connection.generation,
      node: widget.node,
      upid: widget.upid,
      logStart: start,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_discardExpiredInspection);
    _openInspection();
  }

  @override
  void dispose() {
    _findLease?.retire();
    _currentGuestLease?.retire();
    widget.controller.removeListener(_discardExpiredInspection);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TaskDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (controllerChanged) {
      oldWidget.controller.removeListener(_discardExpiredInspection);
      widget.controller.addListener(_discardExpiredInspection);
    }
    if (controllerChanged || _identity(oldWidget) != _identity(widget)) {
      _openInspection();
    }
  }

  void _showPage(int start) {
    if (!_current || start < 0 || start >= _limit || start % _pageSize != 0) {
      return;
    }
    setState(() {
      _findLease?.retire();
      _currentGuestLease?.retire();
      _inspectionRevision++;
      _pageStart = start;
      _findOwnerLost = !_knownFindOwner;
      _inspection = _readPage(start);
    });
  }

  Scaffold _scaffold({
    required Widget body,
    required bool canRefresh,
    Widget? footer,
    VoidCallback? onFind,
  }) => Scaffold(
    appBar: AppBar(
      title: const Text('Task details'),
      actions: [
        if (onFind != null)
          IconButton(
            key: const Key('task-log-find-open'),
            tooltip: 'Find in loaded log',
            onPressed: onFind,
            icon: const Icon(Icons.search_rounded),
          ),
        IconButton(
          key: const Key('task-detail-refresh'),
          tooltip: 'Refresh task status and log',
          onPressed: canRefresh ? () => _showPage(_pageStart) : null,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: body,
    bottomNavigationBar: footer,
  );

  @override
  Widget build(BuildContext context) =>
      WatchBriefTheme(child: _inspectionBody());

  Widget _inspectionBody() => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      if (!_current) {
        return _scaffold(
          body: EmptyState(
            icon: Icons.link_off_rounded,
            title: 'Task details expired.',
            body: widget.backupFollowup == null
                ? 'Go back and reopen the task to load its log again.'
                : 'Refresh the connection, then reopen the follow-up from Backup schedules.',
          ),
          canRefresh: false,
        );
      }
      return FutureBuilder<TaskInspection?>(
        future: _inspection,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return _scaffold(
              body: const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Loading task status and log',
                ),
              ),
              canRefresh: false,
            );
          }
          final detail = snapshot.data;
          if (detail == null) {
            return _scaffold(
              body: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'Task details are no longer available.',
                body:
                    'Check your connection and task permissions, then try again.',
                action: FilledButton.tonalIcon(
                  onPressed: () => _showPage(_pageStart),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                ),
              ),
              canRefresh: true,
            );
          }
          final log = detail.log;
          final entries = log?.entries ?? const <TaskLogEntry>[];
          final reachedLimit = _pageStart + _pageSize >= _limit;
          final hasNext =
              !reachedLimit &&
              log != null &&
              entries.length + log.malformedRecords == _pageSize;
          final hasPrevious = _pageStart > 0;
          final revision = _inspectionRevision;
          final sourceRoute = ModalRoute.of(context);
          bool ownerCurrent() =>
              mounted &&
              _current &&
              !_findOwnerLost &&
              _knownFindOwner &&
              revision == _inspectionRevision &&
              sourceRoute?.isActive == true;
          void findLoaded() {
            if (!ownerCurrent() || sourceRoute?.isCurrent != true) return;
            final page = TaskLogFindPage.fromInspection(detail, _pageStart);
            if (page == null) return;
            _findLease?.retire();
            final lease = TaskLogFindLease(page, ownerCurrent);
            _findLease = lease;
            openTaskLogReview(context, lease);
          }

          return _scaffold(
            body: _taskContent(context, detail, entries, reachedLimit),
            onFind:
                !_findOwnerLost &&
                    detail.logError == null &&
                    log != null &&
                    entries.isNotEmpty &&
                    log.malformedRecords >= 0 &&
                    entries.length + log.malformedRecords <= _pageSize
                ? findLoaded
                : null,
            canRefresh: true,
            footer: hasPrevious || hasNext
                ? _TaskLogPager(
                    onPrevious: hasPrevious
                        ? () => _showPage(_pageStart - _pageSize)
                        : null,
                    onNext: hasNext
                        ? () => _showPage(_pageStart + _pageSize)
                        : null,
                  )
                : null,
          );
        },
      );
    },
  );

  Widget _taskContent(
    BuildContext context,
    TaskInspection detail,
    List<TaskLogEntry> entries,
    bool reachedLimit,
  ) {
    final theme = Theme.of(context);
    final palette = WatchBriefPalette.of(context);
    final controller = widget.controller;
    final evidence = TaskAuditIndex(
      controller.tasks,
      controller.serverTasks,
    ).evidenceFor(widget.node, widget.upid);
    final profileName = controller.active?.name.trim();
    final pageStart = _pageStart;
    final haRequest = isHaMigrationWorker(widget.node, widget.upid);
    final worker = observeTaskWorker(detail, haRequest: haRequest);
    final revision = _inspectionRevision;
    final route = ModalRoute.of(context);
    final temporalScope = evidence.history == null
        ? null
        : controller.taskTemporalContextScope(
            widget.entrySession,
            node: widget.node,
            upid: widget.upid,
          );
    final guestScope = evidence.history == null
        ? null
        : controller.taskCurrentGuestScope(
            widget.entrySession,
            node: widget.node,
            upid: widget.upid,
          );
    bool guestOwnerCurrent() =>
        mounted &&
        identical(widget.controller, controller) &&
        _current &&
        !_findOwnerLost &&
        _knownFindOwner &&
        revision == _inspectionRevision &&
        route?.isActive == true;
    void findCurrentGuest() {
      final scope = guestScope;
      if (scope == null ||
          !guestOwnerCurrent() ||
          route?.isCurrent != true ||
          !controller.isTaskCurrentGuestScopeCurrent(scope)) {
        return;
      }
      _currentGuestLease?.retire();
      final lease = TaskCurrentGuestLease(controller, scope, guestOwnerCurrent);
      _currentGuestLease = lease;
      openTaskCurrentGuest(context, lease);
    }

    TaskInsights getInsights() => TaskInsights.fromInspection(
      detail,
      pageStart: pageStart,
      haRequest: haRequest,
    );
    late final review = TaskClueReview.fromInspection(
      detail,
      pageStart: pageStart,
      haRequest: haRequest,
    );
    bool reviewOwnerCurrent() =>
        mounted &&
        revision == _inspectionRevision &&
        _current &&
        !_findOwnerLost &&
        _knownFindOwner &&
        route?.isActive == true;
    VoidCallback? prepareClueReview() {
      if (!reviewOwnerCurrent() || route?.isCurrent != true) return null;
      final source = review;
      if (source == null) return null;
      return () {
        if (!reviewOwnerCurrent() || route?.isCurrent != true) return;
        _findLease?.retire();
        final lease = TaskLogFindLease.clues(source, reviewOwnerCurrent);
        _findLease = lease;
        openTaskLogReview(context, lease);
      };
    }

    final isTerminalHaWorker =
        worker == TaskWorkerObservation.haAccepted ||
        worker == TaskWorkerObservation.haUnconfirmed;
    final exit = usableTaskExit(detail);
    final label = switch (worker) {
      TaskWorkerObservation.unavailable => 'Unavailable',
      TaskWorkerObservation.unknown ||
      TaskWorkerObservation.stoppedUnknown => 'Unknown',
      TaskWorkerObservation.running => 'Running',
      TaskWorkerObservation.stoppedOk => 'Succeeded',
      TaskWorkerObservation.stoppedNonOk => 'Failed',
      TaskWorkerObservation.haAccepted => 'Request accepted',
      TaskWorkerObservation.haUnconfirmed => 'Request unconfirmed',
    };
    return CustomScrollView(
      key: const Key('task-detail-scroll'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final identity = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (profileName != null && profileName.isNotEmpty) ...[
                          Text(
                            '$profileName / TASK DETAILS',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.muted,
                              letterSpacing: .8,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],
                        Semantics(
                          header: true,
                          child: Text(
                            widget.title,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: palette.ink,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Node: ${widget.node}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: palette.muted,
                          ),
                        ),
                      ],
                    );
                    final result = _TaskWorkerBrief(
                      label: label,
                      worker: worker,
                      exit: exit,
                      note: isTerminalHaWorker
                          ? evidence.session?.detail ??
                                'The HA worker exit does not confirm placement.'
                          : null,
                    );
                    // Give the log vertical room on landscape tablets and windows;
                    // keep each label full-width at larger accessibility scales.
                    if (constraints.maxWidth >= 600 &&
                        MediaQuery.textScalerOf(context).scale(16) <= 21) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: identity),
                          const SizedBox(width: 18),
                          Expanded(child: result),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [identity, const SizedBox(height: 12), result],
                    );
                  },
                ),
                if (detail.statusError case final issue?) ...[
                  const SizedBox(height: 8),
                  MessageCard(
                    title: 'Status could not be loaded',
                    text: issue,
                    tone: MessageTone.warning,
                  ),
                ],
                const SizedBox(height: 12),
                const _BriefSection(number: '01', title: 'Inspection'),
                if (evidence.session != null || evidence.history != null)
                  _TaskAuditCard(
                    session: evidence.session,
                    history: evidence.history,
                    historyWarning: controller.serverTaskMessage,
                    onFindCurrentGuest: guestScope == null
                        ? null
                        : findCurrentGuest,
                    onCompareTimes: temporalScope == null
                        ? null
                        : () {
                            if (mounted &&
                                _inspectionRevision == revision &&
                                _current &&
                                route?.isCurrent == true &&
                                controller.isTaskTemporalContextCurrent(
                                  temporalScope,
                                )) {
                              openTaskTemporalContext(
                                context,
                                controller,
                                temporalScope,
                              );
                            }
                          },
                  ),
                _TaskInsightsSection(
                  key: ValueKey(revision),
                  getInsights: getInsights,
                  prepareClueReview: prepareClueReview,
                  isCurrent: () =>
                      mounted &&
                      _inspectionRevision == revision &&
                      _current &&
                      route?.isCurrent == true,
                ),
                ExpansionTile(
                  key: const Key('task-technical-id'),
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  title: const Text('Technical ID'),
                  leading: const Icon(Icons.fingerprint_rounded),
                  children: [SelectableText(widget.upid)],
                ),
                const SizedBox(height: 12),
                _BriefSection(
                  number: '02',
                  title: 'Task log',
                  trailing:
                      'REQUESTED LINES ${pageStart + 1}–${pageStart + _pageSize}',
                ),
                const SizedBox(height: 6),
                Text(
                  'Logs may contain sensitive information. VirtHelm does not '
                  'save or upload them.',
                  style: theme.textTheme.bodySmall,
                ),
                if (detail.logError case final issue?) ...[
                  const SizedBox(height: 8),
                  MessageCard(
                    title: 'Log could not be loaded',
                    text: issue,
                    tone: MessageTone.warning,
                  ),
                ],
                if (detail.log?.malformedRecords == 0 && entries.isEmpty) ...[
                  const SizedBox(height: 8),
                  const MessageCard(text: 'No task log lines available.'),
                ],
                if ((detail.log?.malformedRecords ?? 0) > 0) ...[
                  const SizedBox(height: 8),
                  MessageCard(
                    title: 'Log page is incomplete',
                    text: entries.isEmpty
                        ? 'No reliable lines were returned for this page.'
                        : 'Some duplicate or invalid lines were omitted.',
                    tone: MessageTone.warning,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (entries.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: palette.line),
              ),
              sliver: SliverList.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final line = entries[index];
                  return Padding(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      index == 0 ? 12 : 3,
                      14,
                      index == entries.length - 1 ? 12 : 3,
                    ),
                    child: MergeSemantics(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            line.number.toString().padLeft(2, '0'),
                            semanticsLabel: 'Line ${line.number}',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              height: 1.45,
                              color: palette.muted,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              line.text,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 13,
                                height: 1.45,
                                color: palette.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          sliver: SliverToBoxAdapter(
            child: Text(
              reachedLimit
                  ? 'This is the last page VirtHelm can read (500-line limit).'
                  : 'VirtHelm reads at most 500 lines, one page at a time.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ),
      ],
    );
  }
}

/// Server worker observations describe this task, never the health of the guest.
class _TaskWorkerBrief extends StatelessWidget {
  const _TaskWorkerBrief({
    required this.label,
    required this.worker,
    this.exit,
    this.note,
  });

  final String label;
  final TaskWorkerObservation worker;
  final String? exit;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final p = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    final attention = worker == TaskWorkerObservation.stoppedNonOk;
    final marker = attention ? p.attention : p.link;
    final icon = switch (worker) {
      TaskWorkerObservation.stoppedNonOk => Icons.cancel_outlined,
      TaskWorkerObservation.stoppedOk => Icons.check_circle_outline_rounded,
      TaskWorkerObservation.running => Icons.timelapse_rounded,
      TaskWorkerObservation.haAccepted => Icons.mark_email_read_outlined,
      TaskWorkerObservation.unavailable => Icons.link_off_rounded,
      TaskWorkerObservation.unknown ||
      TaskWorkerObservation.stoppedUnknown ||
      TaskWorkerObservation.haUnconfirmed => Icons.help_outline_rounded,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: attention ? p.attentionSurface : p.surface,
        border: Border.all(color: p.line),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(width: 4, color: marker),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 17, color: marker),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Worker status',
                        style: text.labelMedium?.copyWith(
                          color: marker,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 3,
                  children: [
                    Text(
                      label,
                      style: text.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                      ),
                    ),
                    if (exit case final value?)
                      Text(
                        'Exit: $value',
                        style: text.bodySmall?.copyWith(color: p.muted),
                      ),
                  ],
                ),
                if (note case final value?) ...[
                  const SizedBox(height: 4),
                  Text(value),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BriefSection extends StatelessWidget {
  const _BriefSection({
    required this.number,
    required this.title,
    this.trailing,
  });
  final String number;
  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final p = WatchBriefPalette.of(context);
    final label = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: p.muted,
      fontWeight: FontWeight.w700,
      letterSpacing: .6,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 3,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text.rich(
                TextSpan(
                  style: label,
                  children: [
                    TextSpan(text: '$number / ', semanticsLabel: ''),
                    TextSpan(text: title),
                  ],
                ),
              ),
            ),
            if (trailing case final value?)
              Text(
                value,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: p.muted),
              ),
          ],
        ),
        const SizedBox(height: 5),
        Divider(height: 1, color: p.line),
      ],
    );
  }
}

class _TaskInsightsSection extends StatefulWidget {
  const _TaskInsightsSection({
    super.key,
    required this.getInsights,
    required this.prepareClueReview,
    required this.isCurrent,
  });

  final TaskInsights Function() getInsights;
  final VoidCallback? Function() prepareClueReview;
  final bool Function() isCurrent;

  @override
  State<_TaskInsightsSection> createState() => _TaskInsightsSectionState();
}

class _TaskInsightsSectionState extends State<_TaskInsightsSection> {
  bool _expanded = false;
  int _expansionRevision = 0;

  @override
  Widget build(BuildContext context) {
    final revision = _expansionRevision;
    return ExpansionTile(
      key: const Key('task-insights'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      leading: const Icon(Icons.manage_search_rounded),
      title: const Text('Task insights'),
      onExpansionChanged: (expanded) => setState(() {
        _expanded = expanded;
        if (expanded) _expansionRevision++;
      }),
      children: [
        Builder(
          builder: (_) {
            final insight = widget.getInsights();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TaskInsightsEvidence(insight: insight),
                if ((_expanded ? widget.prepareClueReview() : null)
                    case final open?)
                  TextButton(
                    key: const Key('task-clue-review-open'),
                    onPressed: () {
                      if (mounted &&
                          _expanded &&
                          _expansionRevision == revision &&
                          widget.isCurrent()) {
                        open();
                      }
                    },
                    child: const Text('Review clue lines'),
                  ),
                _TaskHandoffPreview(
                  key: ValueKey(revision),
                  insight: insight,
                  isCurrent: () =>
                      mounted &&
                      _expanded &&
                      _expansionRevision == revision &&
                      widget.isCurrent(),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _TaskInsightsEvidence extends StatelessWidget {
  const _TaskInsightsEvidence({required this.insight});

  final TaskInsights insight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Observed', style: theme.textTheme.titleSmall),
        Text('Task status: ${insight.workerLabel}'),
        Text('Log evidence: ${insight.logCoverageLabel}'),
        if (insight.clueLabel case final clue?) Text(clue),
        const SizedBox(height: 8),
        Text('Suggested next check', style: theme.textTheme.titleSmall),
        Text(insight.nextCheckLabel),
        const SizedBox(height: 8),
        Text(
          'A log clue does not establish the cause. This view takes no action.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _TaskHandoffPreview extends StatefulWidget {
  const _TaskHandoffPreview({
    super.key,
    required this.insight,
    required this.isCurrent,
  });

  final TaskInsights insight;
  final bool Function() isCurrent;

  @override
  State<_TaskHandoffPreview> createState() => _TaskHandoffPreviewState();
}

class _TaskHandoffPreviewState extends State<_TaskHandoffPreview> {
  bool _expanded = false;
  bool _copying = false;
  int _reviewRevision = 0;
  String? _feedback;

  Future<void> _copy(String text, int revision) async {
    if (!mounted ||
        _copying ||
        !_expanded ||
        _reviewRevision != revision ||
        !widget.isCurrent()) {
      return;
    }
    setState(() {
      _copying = true;
      _feedback = null;
    });
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      copied = true;
    } on PlatformException {
      // The platform message may contain detail that does not belong here.
    } on MissingPluginException {
      // Some platforms do not implement clipboard writes.
    }
    if (!mounted) return;
    setState(() {
      _copying = false;
      if (_expanded && _reviewRevision == revision && widget.isCurrent()) {
        _feedback = copied ? 'Copied to clipboard.' : 'Clipboard copy failed.';
      }
    });
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: const Key('task-handoff'),
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(bottom: 12),
    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
    leading: const Icon(Icons.content_copy_outlined),
    title: const Text('Task handoff'),
    onExpansionChanged: (expanded) => setState(() {
      _expanded = expanded;
      _reviewRevision++;
      _feedback = null;
    }),
    children: [
      Builder(
        builder: (context) {
          final text = widget.insight.handoffText;
          final revision = _reviewRevision;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Review the text below before copying. It leaves out raw logs and task identifiers. Your device may show or retain clipboard text.',
              ),
              const SizedBox(height: 8),
              Text(text, key: const Key('task-handoff-text')),
              const SizedBox(height: 8),
              FilledButton.tonal(
                key: const Key('copy-task-handoff'),
                onPressed: _copying ? null : () => _copy(text, revision),
                child: const Text('Copy handoff'),
              ),
              if (_feedback case final feedback?)
                Semantics(liveRegion: true, child: Text(feedback)),
            ],
          );
        },
      ),
    ],
  );
}

class _TaskAuditCard extends StatelessWidget {
  const _TaskAuditCard({
    required this.session,
    required this.history,
    required this.historyWarning,
    required this.onCompareTimes,
    required this.onFindCurrentGuest,
  });

  final TrackedTask? session;
  final RecentServerTask? history;
  final String? historyWarning;
  final VoidCallback? onCompareTimes;
  final VoidCallback? onFindCurrentGuest;

  String _utc(DateTime value) {
    final utc = value.toUtc();
    final date = utc.toIso8601String().split('.').first.replaceFirst('T', ' ');
    return '$date UTC';
  }

  @override
  Widget build(BuildContext context) {
    final local = session;
    final server = history;
    return ExpansionTile(
      key: const Key('task-audit-evidence'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      leading: const Icon(Icons.fact_check_outlined),
      title: const Text('Task evidence'),
      children: [
        if (local != null) ...[
          Text('Tracked in this session: ${local.outcomeLabel}'),
          Text('Session recorded: ${_utc(local.startedAt)}'),
        ],
        if (server != null) ...[
          if (local != null) const SizedBox(height: 8),
          Text('Recent server history: ${server.workerStateLabel}'),
          Text('Actor: ${server.actor ?? 'Not reported'}'),
          if (server.startedAt case final time?)
            Text('Server start: ${_utc(time)}'),
          if (server.endedAt case final time?)
            Text('Server end: ${_utc(time)}'),
          if (historyWarning case final warning?) ...[
            const SizedBox(height: 6),
            Text(warning, style: Theme.of(context).textTheme.bodySmall),
          ],
          if (onFindCurrentGuest case final open?) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('find-task-current-guest'),
              onPressed: open,
              child: const Text(
                'Find current guest by reported ID',
                textAlign: TextAlign.center,
              ),
            ),
          ],
          if (onCompareTimes case final compare?) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('open-task-worker-overlap'),
              onPressed: compare,
              child: const Text(
                'Compare worker times',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _TaskLogPager extends StatelessWidget {
  const _TaskLogPager({this.onPrevious, this.onNext});

  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          key: const Key('task-log-pager'),
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Wrap(
            alignment: onNext == null ? WrapAlignment.start : WrapAlignment.end,
            spacing: 8,
            runSpacing: 2,
            children: [
              if (onPrevious != null)
                OutlinedButton.icon(
                  onPressed: onPrevious,
                  icon: const Icon(Icons.chevron_left_rounded),
                  label: const Text('Previous 100'),
                ),
              if (onNext != null)
                FilledButton.tonalIcon(
                  onPressed: onNext,
                  icon: const Icon(Icons.chevron_right_rounded),
                  iconAlignment: IconAlignment.end,
                  label: const Text('Next 100'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
