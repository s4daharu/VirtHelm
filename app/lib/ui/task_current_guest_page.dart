import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import 'guest_page.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';

/// Owned by the exact Task Details inspection and revoked when that read
/// changes or the review is covered. A reservation is for one explicit open.
final class TaskCurrentGuestLease extends ChangeNotifier {
  TaskCurrentGuestLease(this.controller, this._scope, this._ownerCurrent);
  final AppController controller;
  TaskCurrentGuestScope? _scope;
  bool Function()? _ownerCurrent;
  bool _disposed = false;
  bool _reserved = false;

  TaskCurrentGuestScope? get current {
    final scope = _scope;
    return scope != null &&
            _ownerCurrent?.call() == true &&
            controller.isTaskCurrentGuestScopeCurrent(scope)
        ? scope
        : null;
  }

  bool Function()? reserve(TaskCurrentGuestScope scope) {
    final owner = _ownerCurrent;
    if (_reserved || owner == null || !identical(current, scope)) return null;
    _reserved = true;
    return () => owner() && controller.isTaskCurrentGuestScopeCurrent(scope);
  }

  void retire() {
    if (_scope == null) return;
    _scope = null;
    _ownerCurrent = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    _scope = null;
    _ownerCurrent = null;
    super.dispose();
  }
}

void openTaskCurrentGuest(BuildContext context, TaskCurrentGuestLease lease) {
  Navigator.of(context).push<void>(_TaskCurrentGuestRoute(lease));
}

final class _TaskCurrentGuestRoute extends MaterialPageRoute<void> {
  _TaskCurrentGuestRoute(this.lease)
    : super(builder: (_) => _TaskCurrentGuestPage(lease));
  final TaskCurrentGuestLease lease;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) lease.retire();
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    lease.dispose();
    super.dispose();
  }
}

class _TaskCurrentGuestPage extends StatelessWidget {
  const _TaskCurrentGuestPage(this.lease);
  final TaskCurrentGuestLease lease;

  String _utc(DateTime time) =>
      '${time.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

  void _openGuest(BuildContext context, TaskCurrentGuestScope scope) {
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final current = lease.reserve(scope);
    if (current == null) return;
    final session = scope.session.connection;
    final guest = scope.report.guest;
    Navigator.of(context).push<void>(
      _TaskGuestDestinationRoute(
        current,
        () => GuestPage(
          controller: lease.controller,
          guest: guest,
          profileId: session.profileId,
          generation: session.generation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    return AnimatedBuilder(
      animation: Listenable.merge([lease.controller, lease]),
      builder: (context, _) {
        final scope = route?.isCurrent == true ? lease.current : null;
        if (scope == null) {
          return const WatchBriefTheme(child: _ExpiredCandidate());
        }
        final candidate = scope.report;
        final guest = candidate.guest;
        final kind = guest.kind == 'qemu' ? 'VM' : 'Container';
        final status = switch (guest.status) {
          'running' => 'Running',
          'stopped' => 'Stopped',
          '' => 'Not reported',
          _ => 'Unknown or unrecognized',
        };
        return WatchBriefTheme(
          child: Scaffold(
            appBar: AppBar(title: const Text('Current guest candidate')),
            body: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                if (candidate.guestDisplayName case final name?)
                  Semantics(
                    header: true,
                    child: Text(
                      name,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                Text('$kind ${guest.vmid} on ${guest.node}'),
                Text('Inventory status: $status'),
                Text(
                  'Inventory observed: ${_utc(candidate.inventoryObservedAt)}',
                ),
                const Divider(height: 30),
                const Text(
                  'The reported worker ID matches this currently visible guest. The ID may have been reused; this match does not identify the guest at the time of the task.',
                ),
                const SizedBox(height: 12),
                Text(
                  'Task history observed: ${_utc(candidate.historyObservedAt)}',
                ),
                Text(
                  'Reported worker start: ${_utc(candidate.workerStartedAt)}',
                ),
                Text('Reported worker end: ${_utc(candidate.workerEndedAt)}'),
                const SizedBox(height: 14),
                FilledButton.tonal(
                  key: const Key('open-task-current-guest-overview'),
                  onPressed: () => _openGuest(context, scope),
                  child: const Text('Open guest overview'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A cover before the ordinary guest page was built must not defer adoption
/// until a subsequent uncovered frame. After adoption the normal guest route
/// owns its independent screen and operation checks.
final class _TaskGuestDestinationRoute extends MaterialPageRoute<void> {
  _TaskGuestDestinationRoute(bool Function() current, Widget Function() guest)
    : super(
        builder: (context) {
          final route = ModalRoute.of(context);
          if (route is! _TaskGuestDestinationRoute || !route._admit(current)) {
            return const WatchBriefTheme(child: _ExpiredCandidate());
          }
          return guest();
        },
      );

  bool? _adopted;
  bool _coveredBeforeAdmission = false;

  bool _admit(bool Function() current) =>
      _adopted ??= isCurrent && !_coveredBeforeAdmission && current();

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && _adopted == null) {
      _coveredBeforeAdmission = true;
    }
    super.didChangeNext(nextRoute);
  }
}

class _ExpiredCandidate extends StatelessWidget {
  const _ExpiredCandidate();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Current guest candidate')),
    body: const EmptyState(
      icon: Icons.link_off_rounded,
      title: 'Guest candidate review expired.',
      body: 'Go back and review the current task evidence again.',
    ),
  );
}
