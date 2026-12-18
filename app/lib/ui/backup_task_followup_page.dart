import 'package:flutter/material.dart';

import '../core/backup_task_followup.dart';
import 'backup_ledger_row.dart';
import 'components.dart';

/// An obsolete detail tap must stay obsolete even if a route covered and
/// uncovered this page before the next frame.
class BackupTaskFollowupRoute extends MaterialPageRoute<void> {
  BackupTaskFollowupRoute({required super.builder});

  int _coverEpoch = 0;
  VoidCallback? _onCover;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) {
      _coverEpoch++;
      _onCover?.call();
    }
    super.didChangeNext(nextRoute);
  }
}

/// Displays one already observed, narrowly scoped task window. No fetch,
/// refresh, restore, cache fallback or task-log parsing is part of this page.
class BackupTaskFollowupPage extends StatefulWidget {
  const BackupTaskFollowupPage({
    super.key,
    required this.report,
    required this.changes,
    required this.isScopeCurrent,
    required this.canInspect,
    required this.onInspect,
  });

  final BackupTaskFollowupReport report;
  final Listenable changes;
  final bool Function() isScopeCurrent;
  final bool Function(ObservedBackupWorker) canInspect;
  final ValueChanged<ObservedBackupWorker> onInspect;

  @override
  State<BackupTaskFollowupPage> createState() => _BackupTaskFollowupPageState();
}

class _BackupTaskFollowupPageState extends State<BackupTaskFollowupPage>
    with WidgetsBindingObserver {
  bool _retired = false;
  BackupTaskFollowupRoute? _owner;

  bool get _scopeCurrent => mounted && !_retired && widget.isScopeCurrent();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.changes.addListener(_checkScope);
    if (!widget.isScopeCurrent()) _retired = true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final owner = route is BackupTaskFollowupRoute ? route : null;
    if (!identical(owner, _owner)) {
      _owner?._onCover = null;
      if (_owner != null) _retired = true;
      _owner = owner;
      owner?._onCover = _refreshLocalControls;
    }
  }

  @override
  void didUpdateWidget(covariant BackupTaskFollowupPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.changes, widget.changes)) {
      oldWidget.changes.removeListener(_checkScope);
      widget.changes.addListener(_checkScope);
      _retired = true;
    }
    if (!identical(oldWidget.report, widget.report) ||
        !widget.isScopeCurrent()) {
      _retired = true;
    }
  }

  void _refreshLocalControls() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_retired) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && mounted && !_retired) {
      setState(() => _retired = true);
    }
  }

  void _checkScope() {
    if (mounted && !_retired && !widget.isScopeCurrent()) {
      setState(() => _retired = true);
    }
  }

  @override
  void dispose() {
    _owner?._onCover = null;
    WidgetsBinding.instance.removeObserver(this);
    widget.changes.removeListener(_checkScope);
    super.dispose();
  }

  String _utc(DateTime time) =>
      '${time.toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC';

  String _outcome(BackupWorkerOutcome outcome) => switch (outcome) {
    BackupWorkerOutcome.reportedNonOk => 'Non-OK worker result reported',
    BackupWorkerOutcome.reportedOk => 'OK worker result reported',
    BackupWorkerOutcome.running => 'Worker was reported running',
    BackupWorkerOutcome.unknown => 'Worker result unavailable',
  };

  void _inspect(
    ObservedBackupWorker worker,
    BackupTaskFollowupRoute owner,
    int epoch,
  ) {
    if (_scopeCurrent &&
        identical(owner, _owner) &&
        owner.isCurrent &&
        owner._coverEpoch == epoch &&
        widget.canInspect(worker)) {
      widget.onInspect(worker);
    }
  }

  Widget _group(BackupWorkerFollowupGroup group, int index) {
    final owner = _owner;
    final epoch = owner?._coverEpoch;
    final worker = group.latestNonOk;
    final timestamp = group.mostRecentKnownNonOkAt;
    final later = group.laterOk?.endedAt;
    return BackupLedgerRow(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${group.node} · VMID ${group.vmid}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text('${group.nonOkCount} non-OK worker result(s) in this view.'),
            Text(
              timestamp == null
                  ? 'Non-OK finish time unavailable.'
                  : 'Most recent dated non-OK finish: ${_utc(timestamp)}',
            ),
            Text(switch (group.followup) {
              BackupWorkerFollowup.laterOkObserved =>
                'Later OK worker observed: ${_utc(later!)}.',
              BackupWorkerFollowup.noLaterOkObserved =>
                'No later OK worker in this limited view.',
              BackupWorkerFollowup.orderUncertain =>
                'The reported times do not establish a later OK worker.',
            }),
            if (worker != null &&
                owner != null &&
                epoch != null &&
                widget.canInspect(worker))
              OutlinedButton(
                key: ValueKey('backup-followup-open-$index'),
                onPressed: () => _inspect(worker, owner, epoch),
                child: const Text('Open non-OK task'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final show = _scopeCurrent;
    final report = widget.report;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup task follow-up', maxLines: 1)),
      body: SafeArea(
        child: ListView(
          key: const Key('backup-task-followup-list'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (!show)
              const MessageCard(
                text:
                    'Reopen from Backup schedules after checking the current connection.',
              )
            else ...[
              const WorkspaceIntro(
                icon: Icons.receipt_long_outlined,
                eyebrow: 'SCHEDULES / TASK HISTORY',
                title: 'Observed backup workers',
                description:
                    'This does not identify scheduled jobs, verify an archive, or '
                    'show that a guest recovered.',
              ),
              const SizedBox(height: 8),
              Text(
                'Task history read ${_utc(report.observedAt)}. This is a limited '
                'view, not a complete record.',
              ),
              const SizedBox(height: 8),
              if (report.isPartial)
                MessageCard(
                  tone: MessageTone.warning,
                  text: [
                    if (report.scanLimited)
                      'The task window was too large to check.',
                    if (report.permissionDeniedNodes > 0)
                      '${report.permissionDeniedNodes} node(s) denied task access.',
                    if (report.failedNodes > 0)
                      '${report.failedNodes} node(s) unavailable.',
                    if (report.omittedRecords > 0)
                      '${report.omittedRecords} task record(s) beyond local limits.',
                    if (report.malformedRecords + report.withheldRows > 0)
                      '${report.malformedRecords + report.withheldRows} disputed or unreadable record(s) withheld.',
                  ].join(' '),
                ),
              if (report.unresolvedWorkerCount > 0)
                Text(
                  '${report.unresolvedWorkerCount} visible worker(s) running or without a usable result.',
                ),
              if (!report.scanLimited && report.groups.isEmpty)
                const MessageCard(
                  text:
                      'No exact-VMID non-OK worker was observed in this view.',
                ),
              for (final (index, group) in report.groups.indexed)
                _group(group, index),
              if (report.unattributed.isNotEmpty) ...[
                const SizedBox(height: 12),
                const SectionHeading(title: 'Workers without an exact VMID'),
                const Text(
                  'These workers are shown separately and are not used for follow-up ordering.',
                ),
                for (final worker in report.unattributed)
                  ListTile(
                    title: Text(worker.node),
                    subtitle: Text(
                      '${_outcome(worker.outcome)}.'
                      '${worker.endedAt == null ? '' : ' Finished ${_utc(worker.endedAt!)}.'}',
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
