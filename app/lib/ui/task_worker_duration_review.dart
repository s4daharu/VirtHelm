import 'package:flutter/material.dart';

import '../core/task_temporal_context.dart';

/// Inline review on the existing revocable worker-overlap route.
class TaskWorkerDurationReview extends StatefulWidget {
  const TaskWorkerDurationReview({
    super.key,
    required this.report,
    required this.utc,
    required this.mayRead,
  });

  final TaskWorkerDurationComparison report;
  final String Function(DateTime) utc;
  final bool Function() mayRead;

  @override
  State<TaskWorkerDurationReview> createState() =>
      _TaskWorkerDurationReviewState();
}

class _TaskWorkerDurationReviewState extends State<TaskWorkerDurationReview> {
  bool _expanded = false;
  int _expansion = 0;
  int? _selected;

  void _choose(TaskWorkerDurationComparison report, int expansion, int index) {
    if (!mounted ||
        !_expanded ||
        expansion != _expansion ||
        !identical(report, widget.report) ||
        !widget.mayRead()) {
      return;
    }
    setState(() => _selected = index);
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final expansion = _expansion;
    return ExpansionTile(
      title: const Text('Compare reported durations'),
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      onExpansionChanged: (expanded) => setState(() {
        _expanded = expanded;
        _expansion++;
        _selected = null;
      }),
      children: [
        if (_expanded && widget.mayRead()) ...[
          const Text(
            'Choose one distinct completed worker of this exact operation on this node. Times are reported to whole seconds; 0 means the same reported second. '
            'Different durations do not prove a speed change or work on the same guest.',
          ),
          if (report.partialHistory || report.withheldRows > 0) ...[
            const SizedBox(height: 6),
            Text(
              report.withheldRows > 0
                  ? '${report.withheldRows} same-operation rows could not be compared.'
                  : 'Only the visible portion of recent task history is shown.',
            ),
          ],
          const SizedBox(height: 8),
          for (var i = 0; i < report.peers.length; i++) ...[
            TextButton(
              key: ValueKey('task-duration-peer-$i'),
              onPressed: () => _choose(report, expansion, i),
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                backgroundColor: _selected == i
                    ? Theme.of(context).colorScheme.secondaryContainer
                    : null,
                foregroundColor: _selected == i
                    ? Theme.of(context).colorScheme.onSecondaryContainer
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ended ${widget.utc(report.peers[i].endedAt)}'),
                  Text('Started ${widget.utc(report.peers[i].startedAt)}'),
                ],
              ),
            ),
            if (_selected == i)
              _DurationDifference(report: report, peer: report.peers[i]),
          ],
        ],
      ],
    );
  }
}

class _DurationDifference extends StatelessWidget {
  const _DurationDifference({required this.report, required this.peer});

  final TaskWorkerDurationComparison report;
  final ReportedWorkerInterval peer;

  String _seconds(int seconds) =>
      '$seconds ${seconds == 1 ? 'second' : 'seconds'}';

  @override
  Widget build(BuildContext context) {
    final delta = report.secondsDifference(peer);
    final sign = delta > 0
        ? '+'
        : delta < 0
        ? '−'
        : '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Selected worker: ${_seconds(report.selected.elapsedSeconds)}',
            ),
            Text('Comparison worker: ${_seconds(peer.elapsedSeconds)}'),
            Text(
              'Difference (selected minus comparison): $sign${_seconds(delta.abs())}',
            ),
          ],
        ),
      ),
    );
  }
}
