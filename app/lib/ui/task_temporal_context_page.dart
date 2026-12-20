import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/task_temporal_context.dart';
import 'task_worker_duration_review.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';

void openTaskTemporalContext(
  BuildContext context,
  AppController controller,
  TaskTemporalContextScope scope,
) {
  if (!controller.isTaskTemporalContextCurrent(scope)) return;
  Navigator.of(context).push<void>(_WorkerOverlapRoute(controller, scope));
}

final class _WorkerOverlapRoute extends MaterialPageRoute<void> {
  _WorkerOverlapRoute(AppController controller, TaskTemporalContextScope scope)
    : super(
        builder: (_) =>
            _WorkerOverlapPage(controller: controller, scope: scope),
      );

  bool _covered = false;
  final _coverChanged = ValueNotifier(false);

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && !_covered) {
      _covered = true;
      // A push and pop in the same frame can leave ModalRoute.isCurrent
      // unchanged. Invalidate the observation independently of that rebuild.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isActive) _coverChanged.value = true;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    _coverChanged.dispose();
    super.dispose();
  }
}

class _WorkerOverlapPage extends StatelessWidget {
  const _WorkerOverlapPage({required this.controller, required this.scope});

  final AppController controller;
  final TaskTemporalContextScope scope;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    return AnimatedBuilder(
      animation: Listenable.merge([
        controller,
        if (route is _WorkerOverlapRoute) route._coverChanged,
      ]),
      builder: (context, _) {
        bool mayRead() =>
            route is _WorkerOverlapRoute &&
            route.isCurrent &&
            !route._covered &&
            controller.isTaskTemporalContextCurrent(scope);
        return WatchBriefTheme(
          child: Scaffold(
            appBar: AppBar(title: const Text('Worker overlap')),
            body: mayRead()
                ? _OverlapReview(report: scope.report, mayRead: mayRead)
                : const EmptyState(
                    icon: Icons.link_off_rounded,
                    title: 'Worker comparison expired.',
                    body:
                        'Go back and open a comparison from current task evidence.',
                  ),
          ),
        );
      },
    );
  }
}

class _OverlapReview extends StatelessWidget {
  const _OverlapReview({required this.report, required this.mayRead});

  final TaskTemporalContext report;
  final bool Function() mayRead;

  String _utc(DateTime time) =>
      '${time.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

  String _result(TemporalWorkerResult outcome) => switch (outcome) {
    TemporalWorkerResult.ok => 'OK worker result reported',
    TemporalWorkerResult.nonOk => 'Non-OK worker result reported',
    TemporalWorkerResult.unknown => 'Worker outcome unknown',
    TemporalWorkerResult.haAccepted =>
      'Request accepted; placement not verified',
    TemporalWorkerResult.haUnconfirmed =>
      'Request unconfirmed; placement unknown',
  };

  Widget _interval(
    String label,
    DateTime start,
    DateTime end,
    TemporalWorkerResult result,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(header: true, child: Text(label)),
      Text('Reported start: ${_utc(start)}'),
      Text('Reported end: ${_utc(end)}'),
      Text(_result(result)),
    ],
  );

  Widget _summary(BuildContext context) {
    final selected = report.selected;
    final withheld = report.unusableRows;
    final matched = report.overlaps.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Same-node worker overlap',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        Text('Node: ${report.node}'),
        Text('History observed: ${_utc(report.observedAt)}'),
        const SizedBox(height: 12),
        const Text(
          'Only visible recent task rows are compared. Overlap does not identify a shared guest or explain an outcome.',
        ),
        if (report.partialHistory) ...[
          const SizedBox(height: 8),
          const Text('Recent task history is partial.'),
        ],
        const Divider(height: 28),
        _interval(
          'Selected worker: ${selected.operationLabel}',
          selected.startedAt,
          selected.endedAt,
          selected.result,
        ),
        if (report.durations case final durations?)
          TaskWorkerDurationReview(
            report: durations,
            utc: _utc,
            mayRead: mayRead,
          ),
        const Divider(height: 28),
        Text(
          matched > 0
              ? '$matched of ${report.comparableRows} comparable rows overlapped.'
              : report.comparableRows == 0
              ? 'No comparable worker intervals.'
              : 'No overlap among the comparable rows.',
        ),
        if (withheld != 0)
          Text(
            withheld == 1
                ? '1 row could not be compared.'
                : '$withheld rows could not be compared.',
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListView.separated(
    padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
    itemCount: 1 + report.overlaps.length,
    separatorBuilder: (context, _) => const Divider(height: 28),
    itemBuilder: (context, index) {
      if (index == 0) return _summary(context);
      final row = report.overlaps[index - 1];
      final seconds = row.overlap.inSeconds;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _interval(row.operationLabel, row.startedAt, row.endedAt, row.result),
          Text('Overlap: $seconds ${seconds == 1 ? 'second' : 'seconds'}'),
        ],
      );
    },
  );
}
