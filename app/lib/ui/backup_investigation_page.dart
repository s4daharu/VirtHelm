import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/task_insights.dart';
import 'app_lock_screen.dart';
import 'components.dart';
import 'foreground_route_observer.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';

class _InvestigationLifecycle with WidgetsBindingObserver {
  _InvestigationLifecycle(this.retire);

  final VoidCallback retire;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) retire();
  }
}

/// One local review. A covered/replaced route cannot regain this case.
final class BackupInvestigationRoute extends MaterialPageRoute<void> {
  BackupInvestigationRoute({
    required this._controller,
    required this._investigation,
    required this._lock,
    required this._sourceOwnerCurrent,
  }) : super(builder: (_) => const _InvestigationPage()) {
    _controller.addListener(_checkSource);
    _lock?.addListener(_checkSource);
    _lifecycle = _InvestigationLifecycle(retire);
    WidgetsBinding.instance.addObserver(_lifecycle);
  }

  final AppController _controller;
  final BackupInvestigationCase _investigation;
  final AppLockController? _lock;
  bool Function()? _sourceOwnerCurrent;
  ValueListenable<Object>? _topStamp;
  late final _InvestigationLifecycle _lifecycle;
  final _changes = ValueNotifier(0);

  BackupInvestigationInspection? _inspection;
  bool _requested = false;
  bool _reading = false;
  bool _disposed = false;
  bool _changeScheduled = false;

  // Listeners may run while Navigator is attaching this route. Activation
  // checks isCurrent separately.
  void _checkSource() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (_lock?.accessible == false ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        _sourceOwnerCurrent?.call() != true ||
        _investigation.current == null) {
      retire();
    }
  }

  void _bindOwner(AppLockController? lock) {
    if (!identical(lock, _lock)) retire();
    final next = ForegroundRouteObserver.stampFor(this);
    if (!identical(_topStamp, next)) {
      if (_topStamp != null) retire();
      _topStamp?.removeListener(retire);
      _topStamp = next;
      _topStamp?.addListener(retire);
    }
  }

  bool get usable {
    if (_disposed || _sourceOwnerCurrent == null || !isCurrent) return false;
    _checkSource();
    return _sourceOwnerCurrent != null;
  }

  BackupInvestigationObservation? get currentObservation =>
      usable ? _investigation.current : null;

  BackupInvestigationInspection? get currentInspection =>
      usable ? _inspection : null;

  void _notifyAfterFrame() {
    if (_disposed || _changeScheduled) return;
    _changeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _changeScheduled = false;
      if (!_disposed) _changes.value++;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void retire() {
    if (_sourceOwnerCurrent == null) return;
    _sourceOwnerCurrent = null;
    _investigation.retire();
    _inspection = null;
    _reading = false;
    _notifyAfterFrame();
  }

  Future<void> _read() async {
    if (!usable || _requested) return;
    _requested = true;
    _reading = true;
    _notifyAfterFrame();
    final result = await _controller.readBackupInvestigation(
      _investigation,
      workspaceCurrent: () => usable,
    );
    if (!usable) return;
    _inspection = result;
    _reading = false;
    _notifyAfterFrame();
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) retire();
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    _disposed = true;
    retire();
    _topStamp?.removeListener(retire);
    _controller.removeListener(_checkSource);
    _lock?.removeListener(_checkSource);
    WidgetsBinding.instance.removeObserver(_lifecycle);
    _changes.dispose();
    super.dispose();
  }
}

class _InvestigationPage extends StatelessWidget {
  const _InvestigationPage();

  String _utc(DateTime time) =>
      '${time.toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ')} UTC';

  String _status(TaskWorkerObservation status) => switch (status) {
    TaskWorkerObservation.stoppedOk =>
      'Later status reported OK for this worker. This does not resolve the earlier non-OK result.',
    TaskWorkerObservation.stoppedNonOk =>
      'Later status reported a non-OK result for this worker.',
    TaskWorkerObservation.running =>
      'Later status reported this worker running.',
    TaskWorkerObservation.unavailable => 'Later task status unavailable.',
    TaskWorkerObservation.unknown ||
    TaskWorkerObservation.stoppedUnknown ||
    TaskWorkerObservation.haAccepted ||
    TaskWorkerObservation.haUnconfirmed =>
      'Later status did not establish a usable result.',
  };

  String _log(TaskLogCoverage coverage) => switch (coverage) {
    TaskLogCoverage.unavailable => 'First log page unavailable.',
    TaskLogCoverage.emptyPage =>
      'No lines were returned on the first page. This does not establish that the whole log is empty.',
    TaskLogCoverage.incompletePage =>
      'The first log page could not be interpreted reliably.',
    TaskLogCoverage.visiblePage =>
      'The first log page returned numbered entries. This does not establish complete log coverage.',
  };

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as BackupInvestigationRoute;
    route._bindOwner(AppLockScope.maybeOf(context));
    final textScale = MediaQuery.textScalerOf(context);
    return WatchBriefTheme(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Backup investigation', maxLines: 2),
          toolbarHeight: (textScale.scale(20) * 2.4 + 12).clamp(56.0, 112.0),
        ),
        body: SafeArea(
          child: AnimatedBuilder(
            animation: route._changes,
            builder: (context, _) {
              final evidence = route.currentObservation;
              if (evidence == null) {
                return const EmptyState(
                  icon: Icons.link_off_outlined,
                  title: 'Investigation expired.',
                  body: 'Go back to the current task follow-up to start again.',
                );
              }
              final inspection = route.currentInspection;
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                key: const Key('backup-investigation-list'),
                children: [
                  const WorkspaceIntro(
                    icon: Icons.fact_check_outlined,
                    eyebrow: 'BACKUP TASK FOLLOW-UP',
                    title: 'One observed backup worker',
                    description:
                        'A non-OK worker result was reported in a limited task-history read.',
                  ),
                  const SizedBox(height: 12),
                  Text('Inventory read: ${_utc(evidence.inventoryObservedAt)}'),
                  Text(
                    'Task history read: ${_utc(evidence.historyObservedAt)}',
                  ),
                  Text('Worker started: ${_utc(evidence.workerStartedAt)}'),
                  Text('Worker finished: ${_utc(evidence.workerEndedAt)}'),
                  const SizedBox(height: 8),
                  Text(
                    'Limited coverage: ${evidence.deniedNodes} node read(s) '
                    'denied; ${evidence.unavailableNodes} unavailable. '
                    'This is not a complete task record.',
                  ),
                  const SizedBox(height: 16),
                  const SectionHeading(title: 'Optional task check'),
                  const Text(
                    'Read the server’s current status and first log page for this exact worker. '
                    'This review shows only a summary, not raw status or log text.',
                  ),
                  const SizedBox(height: 8),
                  if (!route._requested)
                    FilledButton.tonal(
                      key: const Key('backup-investigation-read'),
                      onPressed: route._read,
                      child: const Text('Read task status and log'),
                    )
                  else if (route._reading)
                    Semantics(
                      liveRegion: true,
                      child: const Text('Reading this task…'),
                    )
                  else if (inspection == null)
                    const Text(
                      'This task check could not confirm the selected worker. No log evidence was accepted.',
                    )
                  else
                    Column(
                      key: const Key('backup-investigation-receipt'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Task check read: ${_utc(inspection.readAt)}'),
                        Text(_status(inspection.worker)),
                        Text(_log(inspection.logCoverage)),
                      ],
                    ),
                  const SizedBox(height: 16),
                  const SectionHeading(title: 'Keep the next check separate'),
                  const Text(
                    'This does not identify a current guest or archive, explain the cause, '
                    'or verify recovery. Check the current guest or archive separately.',
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
