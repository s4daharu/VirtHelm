import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/task_worker_repeats.dart';
import 'theme.dart';

void openTaskWorkerRepeats(
  BuildContext context,
  AppController controller,
  TaskWorkerRepeatScope scope,
) {
  if (!controller.isTaskWorkerRepeatCurrent(scope)) return;
  Navigator.of(context).push<void>(_WorkerRepeatRoute(controller, scope));
}

final class _WorkerRepeatRoute extends MaterialPageRoute<void> {
  _WorkerRepeatRoute(AppController controller, TaskWorkerRepeatScope scope)
    : super(builder: (_) => _WorkerRepeatPage(controller, scope));

  bool covered = false;
  final coverChanged = ValueNotifier(false);

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && !covered) {
      // Never let a push/pop in one frame re-expose a previously covered view.
      covered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isActive) coverChanged.value = true;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    coverChanged.dispose();
    super.dispose();
  }
}

class _WorkerRepeatPage extends StatelessWidget {
  const _WorkerRepeatPage(this.controller, this.scope);

  final AppController controller;
  final TaskWorkerRepeatScope scope;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.4 + 12)
            .clamp(56.0, 112.0),
        title: const Text('Repeated worker results', maxLines: 2),
      ),
      body: AnimatedBuilder(
        animation: Listenable.merge([
          controller,
          if (route is _WorkerRepeatRoute) route.coverChanged,
        ]),
        builder: (_, _) =>
            route is _WorkerRepeatRoute &&
                route.isCurrent &&
                !route.covered &&
                controller.isTaskWorkerRepeatCurrent(scope)
            ? _WorkerRepeatReport(scope.report)
            : const EmptyState(
                icon: Icons.link_off_rounded,
                title: 'Worker review expired',
                body: 'Go back to Tasks and reopen the current review.',
              ),
      ),
    );
  }
}

String _utc(DateTime time) =>
    '${time.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

class _WorkerRepeatReport extends StatelessWidget {
  const _WorkerRepeatReport(this.report);

  final TaskWorkerRepeatReport report;

  Widget _summary(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Task history observed: ${_utc(report.observedAt)}'),
      const SizedBox(height: 8),
      const Text(
        'Groups report two or more distinct non-OK workers with the same node '
        'and operation. This review uses only the loaded task window, regardless '
        'of your Tasks filters.',
      ),
      const SizedBox(height: 8),
      const Text(
        'This is not a failure rate and does not identify a shared guest, '
        'a retry, or a cause. It does not create alerts.',
      ),
      const SizedBox(height: 12),
      if (report.isPartial) ...[
        Text(
          'Some evidence is incomplete',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (report.scanLimited)
          const Text('The observation exceeded the review limit.'),
        if (report.permissionDeniedNodes > 0)
          Text(
            'Nodes without task-read permission: ${report.permissionDeniedNodes}',
          ),
        if (report.failedNodes > 0)
          Text('Node task reads that failed: ${report.failedNodes}'),
        if (report.malformedRecords > 0)
          Text(
            'Malformed records left out by the task read: ${report.malformedRecords}',
          ),
        if (report.omittedRecords > 0)
          Text(
            'Records omitted by the task window limit: ${report.omittedRecords}',
          ),
        if (report.withheldRows > 0)
          Text(
            'Rows withheld for invalid or ambiguous evidence: ${report.withheldRows}',
          ),
      ],
      if (report.excludedRows > 0)
        Text(
          'OK, running, unknown, or HA request results left out: ${report.excludedRows}',
        ),
      Text(
        'Comparable non-OK results, including single reports: ${report.nonOkRows}',
      ),
      if (report.groups.isEmpty) ...[
        const SizedBox(height: 12),
        const Text(
          'No repeats were found among comparable rows. Other workers may '
          'not be visible in this window.',
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) => ListView.separated(
    key: const Key('worker-repeat-scroll'),
    padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
    itemCount: 1 + report.groups.length,
    separatorBuilder: (_, _) => const Divider(height: 32),
    itemBuilder: (context, index) {
      if (index == 0) return _summary(context);
      final group = report.groups[index - 1];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              group.operationLabel,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Text(group.node),
          Text(
            '${group.completions.length} non-OK worker reports',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          const Text('Reported completions (UTC)'),
          for (final time in group.completions) Text(_utc(time)),
        ],
      );
    },
  );
}
