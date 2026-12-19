import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/incident_node_timeline.dart';
import '../core/incident_triage.dart';
import '../core/task_temporal_context.dart';
import 'app_lock_screen.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';

void openIncidentNodeTimeline(
  BuildContext context,
  AppController controller,
  IncidentTriageRecord occurrence,
) {
  if (ModalRoute.of(context)?.isCurrent != true ||
      AppLockScope.maybeOf(context)?.accessible == false) {
    return;
  }
  final scope = controller.incidentNodeTimelineScope(occurrence);
  if (scope == null) return;
  Navigator.of(context).push<void>(_IncidentTimelineRoute(controller, scope));
}

final class _IncidentTimelineRoute extends MaterialPageRoute<void> {
  _IncidentTimelineRoute(
    AppController controller,
    IncidentNodeTimelineScope scope,
  ) : super(builder: (_) => _IncidentTimelinePage(controller, scope));

  var covered = false;
  final coverChange = ValueNotifier(false);

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && !covered) {
      // Close even if a covering route is pushed and popped in one frame.
      covered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isActive) coverChange.value = true;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    coverChange.dispose();
    super.dispose();
  }
}

class _IncidentTimelinePage extends StatefulWidget {
  const _IncidentTimelinePage(this.controller, this.scope);

  final AppController controller;
  final IncidentNodeTimelineScope scope;

  @override
  State<_IncidentTimelinePage> createState() => _IncidentTimelinePageState();
}

class _IncidentTimelinePageState extends State<_IncidentTimelinePage>
    with WidgetsBindingObserver {
  bool _retired = false;
  AppLockController? _lock;
  _IncidentTimelineRoute? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_validate);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lock = AppLockScope.maybeOf(context);
    if (!identical(lock, _lock)) {
      _lock?.removeListener(_validate);
      if (_lock != null) _retired = true;
      _lock = lock;
      _lock?.addListener(_validate);
    }
    final route = ModalRoute.of(context);
    if (_route == null && route is _IncidentTimelineRoute) {
      _route = route;
      route.coverChange.addListener(_validate);
    }
    if (!identical(route, _route) || !_hasEvidence) _retired = true;
  }

  bool get _hasEvidence =>
      _route?.covered == false &&
      _lock?.accessible != false &&
      widget.controller.isIncidentNodeTimelineCurrent(widget.scope);

  void _validate() {
    if (!_hasEvidence) _retire();
  }

  void _retire() {
    if (!_retired && mounted) setState(() => _retired = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retire();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_validate);
    _lock?.removeListener(_validate);
    _route?.coverChange.removeListener(_validate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WatchBriefTheme(
    child: Scaffold(
      appBar: AppBar(
        title: const Text(
          'Node incident timeline',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: !_retired && _route?.isCurrent == true && _hasEvidence
          ? _Timeline(report: widget.scope.report)
          : const EmptyState(
              icon: Icons.history_toggle_off_rounded,
              title: 'Timeline expired',
              body:
                  'Go back to Incidents and open a review from current evidence.',
            ),
    ),
  );
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.report});

  final IncidentNodeTimeline report;

  String _utc(DateTime date) {
    final iso = date.toUtc().toIso8601String().replaceFirst('T', ' ');
    final seconds = iso.endsWith('.000Z')
        ? iso.substring(0, iso.length - 5)
        : iso.substring(0, iso.length - 1);
    return '$seconds UTC';
  }

  @override
  Widget build(BuildContext context) {
    final foreground =
        report.anchor.marker == NodeIncidentMarker.foregroundRuleTrigger;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
      itemCount: report.workers.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 28),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  report.anchor.node,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                foreground
                    ? 'Foreground node CPU rule originally triggered'
                    : 'Node state observed in inventory',
              ),
              Text(_utc(report.anchor.observedAt)),
              const SizedBox(height: 12),
              Text('History read: ${_utc(report.historyObservedAt)}'),
              Text('Review from ${_utc(report.from)} to ${_utc(report.to)}'),
              const SizedBox(height: 12),
              const Text(
                'This is not the start of an outage. Only completed workers from loaded history are shown. Proximity in time does not explain the incident.',
              ),
              if (report.historyLimited)
                const Text('Loaded task history has coverage limits.'),
              if (report.withheldRows != 0)
                Text('${report.withheldRows} rows could not be compared.'),
              const SizedBox(height: 10),
              Semantics(
                header: true,
                child: Text(
                  report.workers.isEmpty
                      ? 'No comparable worker intervals in the loaded window'
                      : 'Reported worker intervals',
                ),
              ),
            ],
          );
        }
        final worker = report.workers[index - 1];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                worker.operationLabel,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Text('Reported start: ${_utc(worker.startedAt)}'),
            Text('Reported end: ${_utc(worker.endedAt)}'),
            Text(switch (worker.result) {
              TemporalWorkerResult.ok => 'OK worker result reported',
              TemporalWorkerResult.nonOk => 'Non-OK worker result reported',
              TemporalWorkerResult.unknown => 'Worker outcome unknown',
              TemporalWorkerResult.haAccepted =>
                'Request accepted; placement not verified',
              TemporalWorkerResult.haUnconfirmed =>
                'Request unconfirmed; placement unknown',
            }),
          ],
        );
      },
    );
  }
}
