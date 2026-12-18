import 'package:flutter/material.dart';

import '../core/node_cpu_pressure.dart';
import 'node_brief.dart';
import 'theme.dart';

void openNodeCpuPressureReview(
  BuildContext context, {
  required String node,
  required Listenable changes,
  required bool Function() isCurrent,
  required NodeCpuPressureReview Function() readReport,
}) {
  if (!isCurrent()) return;
  Navigator.of(
    context,
  ).push<void>(_NodeCpuPressureRoute(node, changes, isCurrent, readReport));
}

final class _NodeCpuPressureRoute extends MaterialPageRoute<void> {
  _NodeCpuPressureRoute(
    String node,
    Listenable changes,
    bool Function() isCurrent,
    NodeCpuPressureReview Function() readReport,
  ) : super(
        builder: (_) =>
            _NodeCpuPressurePage(node, changes, isCurrent, readReport),
      );

  bool covered = false;
  final coverChanged = ValueNotifier(false);

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && !covered) {
      // A same-frame push/pop must not expose this earlier review again.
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

class _NodeCpuPressurePage extends StatelessWidget {
  const _NodeCpuPressurePage(
    this.node,
    this.changes,
    this.isCurrent,
    this.readReport,
  );

  final String node;
  final Listenable changes;
  final bool Function() isCurrent;
  final NodeCpuPressureReview Function() readReport;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    return NodeBriefScaffold(
      appBar: AppBar(
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.4 + 8)
            .clamp(56.0, 108.0),
        title: const Text('High CPU readings', maxLines: 2),
      ),
      body: AnimatedBuilder(
        animation: Listenable.merge([
          changes,
          if (route is _NodeCpuPressureRoute) route.coverChanged,
        ]),
        builder: (_, _) =>
            route is _NodeCpuPressureRoute &&
                route.isCurrent &&
                !route.covered &&
                isCurrent()
            ? _CpuReview(node, readReport())
            : const EmptyState(
                icon: Icons.link_off_rounded,
                title: 'CPU review expired',
                body: 'Go back to Node Metrics and reopen current history.',
              ),
      ),
    );
  }
}

String _utc(DateTime date) =>
    '${date.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

String _percent(double fraction) => '${(fraction * 100).toStringAsFixed(1)}%';

class _CpuReview extends StatelessWidget {
  const _CpuReview(this.node, this.report);

  final String node;
  final NodeCpuPressureReview report;

  Widget _summary() {
    final cadence = report.cadenceSeconds;
    return NodeBriefMasthead(
      label: '${report.timeframe.label} history · CPU averages',
      name: node,
      details: [
        const Text(
          'Review threshold: ${NodeCpuPressureReview.thresholdPercent}%. '
          'This is not an alert.',
        ),
        Text('Requested lookback begins: ${_utc(report.windowStart)}'),
        Text('History loaded: ${_utc(report.readAt)}'),
        Text(
          '${report.highReadingCount} high readings out of '
          '${report.usableReadings} usable CPU readings.',
        ),
        if (report.unknownCpuRows > 0)
          Text('CPU not reported: ${report.unknownCpuRows} rows.'),
        if (report.invalidCpuRows > 0)
          Text('Invalid CPU figures: ${report.invalidCpuRows} rows.'),
        if (report.duplicateRows > 0)
          Text(
            'Rows with disputed duplicate timestamps: ${report.duplicateRows}.',
          ),
        if (report.invalidTimeRows > 0)
          Text(
            'Rows with invalid or future timestamps: ${report.invalidTimeRows}.',
          ),
        if (report.beforeWindowRows > 0)
          Text(
            'Rows before the requested lookback: ${report.beforeWindowRows}.',
          ),
        if (report.malformedRows > 0)
          Text(
            'Malformed rows left out by the history read: ${report.malformedRows}.',
          ),
        if (report.truncated) const Text('The history read was truncated.'),
        if (report.aboveReviewLimit)
          const Text('The response exceeded the local review limit.'),
        if (cadence == null)
          const Text(
            'Timing evidence did not confirm the expected sample spacing. '
            'Usable high readings are shown individually.',
          )
        else
          Text(
            'Observed spacing: $cadence seconds. '
            'Wider gaps between timestamps: ${report.gapCount!}.',
          ),
        const Text(
          'Consecutive readings are adjacent reported averages on the '
          'observed spacing. They do not establish continuous high load, '
          'its duration, or its cause.',
        ),
        if (report.usableReadings == 0)
          const Text('No usable CPU readings for the requested lookback.')
        else if (report.highReadingCount == 0)
          const Text('No usable readings reached the review threshold.'),
      ],
    );
  }

  Widget _sequence(BuildContext context, ConsecutiveNodeCpuReadings sequence) =>
      NodeBriefRow(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                '${sequence.count} consecutive high readings',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Text('First reported: ${_utc(sequence.first.timestamp)}'),
            Text('Last reported: ${_utc(sequence.last.timestamp)}'),
            Text(
              'Highest reported: ${_percent(sequence.peak.average)} '
              'at ${_utc(sequence.peak.timestamp)}',
            ),
          ],
        ),
      );

  Widget _individual(BuildContext context, ReportedNodeCpu reading) =>
      NodeBriefRow(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Individual high reading: ${_percent(reading.average)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(_utc(reading.timestamp)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListView.builder(
      key: const Key('node-cpu-pressure-scroll'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
      itemCount: 1 + report.sequences.length + report.standaloneHighs.length,
      itemBuilder: (context, index) {
        if (index == 0) return _summary();
        if (index <= report.sequences.length) {
          return _sequence(context, report.sequences[index - 1]);
        }
        return _individual(
          context,
          report.standaloneHighs[index - 1 - report.sequences.length],
        );
      },
    ),
  );
}
