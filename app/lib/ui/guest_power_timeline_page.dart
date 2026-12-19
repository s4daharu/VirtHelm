import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/guest_power_timeline.dart';
import '../core/incident_node_timeline.dart' show IncidentNodeTimeline;
import '../core/models.dart';
import '../core/task_temporal_context.dart' show TemporalWorkerResult;
import 'app_lock_screen.dart';
import 'theme.dart';

/// Own the entry for the lifetime of this particular guest and Overview tab.
class GuestPowerTimelineEntry extends StatefulWidget {
  const GuestPowerTimelineEntry({
    super.key,
    required this.app,
    required this.guest,
  });
  final AppController app;
  final Guest guest;
  @override
  State<GuestPowerTimelineEntry> createState() => _EntryState();
}

class _EntryState extends State<GuestPowerTimelineEntry>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _invalidate();
    } else if (mounted) {
      setState(() {});
    }
  }

  TabController? _tabs;
  AppLockController? _lock;
  _TimelineRoute? _open;
  int _epoch = 0;
  void _invalidate() {
    _epoch++;
    _open?.retire();
  }

  void _checkTab() {
    if (_tabs?.index != 0) {
      _invalidate();
    } else if (mounted) {
      // The previous entry callback stays retired. A return to Overview
      // paints a new callback for the still-current observation.
      setState(() {});
    }
  }

  void _checkLock() {
    if (_lock?.accessible == false) _invalidate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.maybeOf(context);
    final lock = AppLockScope.maybeOf(context);
    if (!identical(_tabs, tabs) || !identical(_lock, lock)) {
      _invalidate();
      _tabs?.removeListener(_checkTab);
      _lock?.removeListener(_checkLock);
      _tabs = tabs;
      _lock = lock;
      tabs?.addListener(_checkTab);
      lock?.addListener(_checkLock);
    }
  }

  @override
  void didUpdateWidget(GuestPowerTimelineEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.app, widget.app) ||
        !identical(oldWidget.guest, widget.guest)) {
      _invalidate();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _invalidate();
    _tabs?.removeListener(_checkTab);
    _lock?.removeListener(_checkLock);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final resumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    final scope = app.guestPowerTimelineScope(widget.guest);
    final epoch = _epoch;
    return OutlinedButton.icon(
      key: const Key('guest-power-timeline-entry'),
      icon: const Icon(Icons.history_rounded),
      label: const Text('Review power worker history'),
      onPressed: scope == null || !resumed || _lock?.accessible == false
          ? null
          : () async {
              if (!mounted ||
                  _epoch != epoch ||
                  !identical(widget.app, app) ||
                  !identical(widget.guest, scope.guest) ||
                  _tabs?.index != 0 ||
                  _lock?.accessible == false ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              final report = app.readGuestPowerTimeline(scope);
              if (report == null || _open != null) return;
              final route = _TimelineRoute(app, scope, report, _lock);
              _open = route;
              try {
                await Navigator.of(context).push<void>(route);
              } finally {
                if (identical(_open, route)) _open = null;
              }
            },
    );
  }
}

final class _TimelineRoute extends MaterialPageRoute<void> {
  _TimelineRoute(this.app, this.scope, this.report, this.lock)
    : super(builder: (_) => const _TimelinePage()) {
    app.addListener(_check);
  }
  final AppController app;
  final GuestPowerTimelineScope scope;
  final AppLockController? lock;
  final GuestPowerTimeline report;
  final changed = ValueNotifier(false);
  bool retired = false, disposed = false;
  bool get current => !retired && app.isGuestPowerTimelineCurrent(scope);
  void _check() {
    if (!current) retire();
  }

  void retire() {
    if (retired || disposed) return;
    retired = true;
    scheduleMicrotask(() {
      if (!disposed) changed.value = true;
    });
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) retire();
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    disposed = true;
    app.removeListener(_check);
    changed.dispose();
    super.dispose();
  }
}

class _TimelinePage extends StatelessWidget {
  const _TimelinePage();
  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as _TimelineRoute;
    if (!identical(AppLockScope.maybeOf(context), route.lock) ||
        route.lock?.accessible == false) {
      route.retire();
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Power worker history', maxLines: 2),
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.4 + 12)
            .clamp(56.0, 112.0),
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: route.changed,
          builder: (context, _) {
            if (!route.isCurrent || !route.current) {
              return const EmptyState(
                icon: Icons.link_off_rounded,
                title: 'Timeline expired',
                body: 'Go back to Overview and reopen the current history.',
              );
            }
            final guest = route.scope.guest;
            final report = route.report;
            final utc = IncidentNodeTimeline.utcLabel;
            return ListView.separated(
              key: const Key('guest-power-timeline-report'),
              padding: const EdgeInsets.all(18),
              itemCount: 1 + report.workers.length,
              separatorBuilder: (_, _) => const Divider(height: 24),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid} on ${guest.node}',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text('History observed: ${utc(report.observedAt)}'),
                      const SizedBox(height: 8),
                      const Text(
                        'Completed direct power workers reported for this ID, newest start first. A worker result does not prove a power state or a cause. IDs can be reused; these rows may predate the current guest.',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Only the loaded task window is shown. Running workers, HA requests and other operations are not included.',
                      ),
                      if (report.limited)
                        const Text(
                          'Coverage is limited by missing, disputed or omitted evidence.',
                        ),
                      if (report.unscannable)
                        const Text(
                          'Worker details withheld: discarded or truncated rows may contain conflicting identities.',
                        )
                      else if (report.workers.isEmpty)
                        const Text(
                          'No matching completed workers in this observation. Other activity may not be visible.',
                        ),
                    ],
                  );
                }
                final worker = report.workers[index - 1];
                final result = switch (worker.result) {
                  TemporalWorkerResult.ok => 'OK',
                  TemporalWorkerResult.nonOk => 'non-OK',
                  _ => 'unknown',
                };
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
                    Text('Worker result: $result'),
                    Text('Started: ${utc(worker.startedAt)}'),
                    Text('Ended: ${utc(worker.endedAt)}'),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
