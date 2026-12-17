import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/task_audit.dart';
import 'components.dart';
import 'theme.dart';

/// Task logs are fetched on demand per page; nothing is persisted.
class TaskDetailsPage extends StatefulWidget {
  const TaskDetailsPage({
    super.key,
    required this.controller,
    required this.entrySession,
    required this.node,
    required this.upid,
    required this.title,
  });

  final AppController controller;
  final ForegroundReadSession entrySession;
  final String node;
  final String upid;
  final String title;

  @override
  State<TaskDetailsPage> createState() => _TaskDetailsPageState();
}

class _TaskDetailsPageState extends State<TaskDetailsPage> {
  static const _pageSize = 100;
  static const _limit = 500;

  ForegroundReadSession? _session;
  Future<TaskInspection?>? _inspection;
  int _pageStart = 0;

  bool get _current =>
      _session != null && widget.controller.taskInspectionSession == _session;

  void _openInspection() {
    final entrySession = widget.entrySession;
    _session = widget.controller.taskInspectionSession == entrySession
        ? entrySession
        : null;
    _pageStart = 0;
    _inspection = _current ? _readPage(0) : null;
  }

  void _discardExpiredInspection() {
    if (_session == null || _current) return;
    setState(() {
      _session = null;
      _inspection = null;
      _pageStart = 0;
    });
  }

  (ForegroundReadSession, String, String) _identity(TaskDetailsPage page) =>
      (page.entrySession, page.node, page.upid);

  Future<TaskInspection?> _readPage(int start) => _current
      ? widget.controller.inspectTask(
          profileId: widget.entrySession.connection.profileId,
          generation: widget.entrySession.connection.generation,
          node: widget.node,
          upid: widget.upid,
          logStart: start,
        )
      : Future<TaskInspection?>.value();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_discardExpiredInspection);
    _openInspection();
  }

  @override
  void dispose() {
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
      _pageStart = start;
      _inspection = _readPage(start);
    });
  }

  Scaffold _scaffold({
    required Widget body,
    required bool canRefresh,
    Widget? footer,
  }) => Scaffold(
    appBar: AppBar(
      title: const Text('Task details'),
      actions: [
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
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      if (!_current) {
        return _scaffold(
          body: const EmptyState(
            icon: Icons.link_off_rounded,
            title: 'Task details expired.',
            body: 'Go back and reopen the task to load its log again.',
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
          return _scaffold(
            body: _taskContent(context, detail, entries, reachedLimit),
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
    final status = detail.status;
    final controller = widget.controller;
    final evidence = TaskAuditIndex(
      controller.tasks,
      controller.serverTasks,
    ).evidenceFor(widget.node, widget.upid);
    final isTerminalHaWorker =
        status?.isDone == true && isHaMigrationWorker(widget.node, widget.upid);
    final label = isTerminalHaWorker
        ? (status!.succeeded ? 'Request accepted' : 'Request unconfirmed')
        : status == null
        ? 'Unavailable'
        : !status.isDone
        ? status.status
        : status.succeeded
        ? 'Succeeded'
        : status.exitStatus == null
        ? 'Unknown'
        : 'Failed';
    return CustomScrollView(
      key: const Key('task-detail-scroll'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ResourceIdentity(
                          icon: Icons.receipt_long_outlined,
                          title: widget.title,
                          subtitle: 'Node: ${widget.node}',
                          status: StatusChip(
                            status: label,
                            icon: label.trim().toLowerCase() == 'running'
                                ? Icons.timelapse_rounded
                                : null,
                          ),
                        ),
                        if (isTerminalHaWorker) ...[
                          const SizedBox(height: 8),
                          Text(
                            evidence.session?.detail ??
                                'The HA worker exit does not confirm placement.',
                          ),
                        ],
                        if (status?.exitStatus case final exit?) ...[
                          const SizedBox(height: 8),
                          Text('Exit: $exit'),
                        ],
                      ],
                    ),
                  ),
                ),
                if (detail.statusError case final issue?) ...[
                  const SizedBox(height: 8),
                  MessageCard(
                    title: 'Status could not be loaded',
                    text: issue,
                    tone: MessageTone.warning,
                  ),
                ],
                if (evidence.session != null || evidence.history != null)
                  _TaskAuditCard(
                    session: evidence.session,
                    history: evidence.history,
                    historyWarning: controller.serverTaskMessage,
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
                SectionHeading(
                  title: 'Task log',
                  trailing:
                      'REQUESTED LINES ${_pageStart + 1}–${_pageStart + _pageSize}',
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
                color: theme.cardTheme.color ?? theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: theme.colorScheme.outlineVariant),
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
                    child: Text(
                      '${line.number}: ${line.text}',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        height: 1.45,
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

class _TaskAuditCard extends StatelessWidget {
  const _TaskAuditCard({
    required this.session,
    required this.history,
    required this.historyWarning,
  });

  final TrackedTask? session;
  final RecentServerTask? history;
  final String? historyWarning;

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
