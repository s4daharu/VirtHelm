import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_replication_review.dart';
import '../core/replication_configuration.dart';
import 'components.dart';

/// A cover followed by a pop can occur before an inherited-route rebuild.
/// Retire this observation synchronously and never revive this route's reads.
class ReplicationConfigurationRoute extends MaterialPageRoute<void> {
  ReplicationConfigurationRoute({required super.builder});
  bool _retired = false;
  VoidCallback? _onRetire;

  void _retire() {
    if (_retired) return;
    _retired = true;
    _onRetire?.call();
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _retire();
    super.didChangeNext(nextRoute);
  }

  @override
  bool didPop(void result) {
    final popped = super.didPop(result);
    if (popped) _retire();
    return popped;
  }
}

class ReplicationConfigurationPage extends StatefulWidget {
  const ReplicationConfigurationPage({
    super.key,
    required this.controller,
    required this.session,
    this.maintenanceScope,
  });
  final MaintenanceReviewScope? maintenanceScope;
  final AppController controller;
  final ClusterObservationSession session;
  @override
  State<ReplicationConfigurationPage> createState() =>
      _ReplicationConfigurationState();
}

class _ReplicationConfigurationState
    extends State<ReplicationConfigurationPage> {
  ReplicationConfiguration? _result;
  String? _error;
  late final AppController _owner;
  late final ClusterObservationSession _session;
  late final MaintenanceReviewScope? _scope;
  ReplicationConfigurationRoute? _route;
  bool _started = false;
  bool _expired = false;
  bool _covered = false;
  bool _loading = false;
  bool get _current =>
      !_expired &&
      _route?._retired == false &&
      identical(widget.controller, _owner) &&
      widget.session == _session &&
      _owner.replicationConfigurationSession == _session &&
      widget.maintenanceScope == _scope &&
      _nodeCurrent;
  bool get _nodeCurrent {
    final scope = _scope;
    return scope == null ||
        (scope.session == _session &&
            _owner.maintenanceReviewScope(scope.node) == scope &&
            NodeReplicationReview.hasExactNode(scope.inventory, scope.node));
  }

  @override
  void initState() {
    super.initState();
    _owner = widget.controller;
    _session = widget.session;
    _scope = widget.maintenanceScope;
    _owner.addListener(_checkSession);
  }

  @override
  void dispose() {
    _route?._onRetire = null;
    _owner.removeListener(_checkSession);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final owner = route is ReplicationConfigurationRoute ? route : null;
    if (!identical(_route, owner)) {
      if (_route != null) _expire();
      _route?._onRetire = null;
      _route = owner;
      owner?._onRetire = _retireForRoute;
    }
    if (owner?._retired == true) {
      _covered = true;
      _expire();
    }
    final front = ModalRoute.isCurrentOf(context) == true;
    if (front && !_started) {
      _started = true;
      unawaited(_read());
    } else if (!front && _started) {
      _covered = true;
      _expire();
    }
  }

  @override
  void didUpdateWidget(ReplicationConfigurationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        oldWidget.session != widget.session ||
        oldWidget.maintenanceScope != widget.maintenanceScope) {
      _expire();
    }
  }

  void _retireForRoute() {
    _covered = true;
    _expire();
    // Navigator can be locked during route hooks; invalidate evidence now
    // and refresh presentation after the current frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _expire() {
    _expired = true;
    _result = null;
    _error = null;
    _loading = false;
  }

  void _checkSession() {
    if (!mounted || _expired || _current) return;
    setState(_expire);
  }

  Future<void> _read() async {
    if (!mounted ||
        !_current ||
        _loading ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() {
      _loading = true;
      _result = null;
      _error = null;
    });
    ReplicationConfiguration? result;
    String? error;
    try {
      result = await _owner.inspectReplicationConfiguration(_session);
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'Access denied. Proxmox filters replication jobs by VM.Audit on each guest.'
          : 'Could not read replication configuration.';
    } catch (_) {
      error = 'Could not read replication configuration.';
    }
    if (!mounted || !_current || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() {
      _result = result;
      _error =
          error ??
          (result == null ? 'No current observation is available.' : null);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final result = current ? _result : null;
    final scope = _scope;
    final review = scope != null && result != null
        ? NodeReplicationReview.fromObservations(
            scope.inventory,
            scope.node,
            result,
          )
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(scope == null ? 'Replication' : 'Dependencies'),
        actions: [
          IconButton(
            tooltip: 'Reload replication configuration',
            onPressed: current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: ListView.builder(
            key: const Key('replication-configuration-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount:
                1 +
                (scope == null
                    ? result?.entries.length ?? 0
                    : review?.entries.length ?? 0),
            itemBuilder: (context, index) {
              if (index != 0) {
                final entry = review?.entries[index - 1];
                final job = entry?.job ?? result!.entries[index - 1];
                final heading =
                    entry != null &&
                    (index == 1 ||
                        review!.entries[index - 2].relation != entry.relation);
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (heading)
                          Semantics(
                            header: true,
                            child: Text(
                              entry.relation.label,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        Text(
                          'Job ${job.id}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text('Guest ID: ${job.guest}'),
                        Text('Configured target: ${job.target}'),
                        if (entry != null)
                          Text(
                            entry.guestNode == null
                                ? 'Guest location: not established'
                                : 'Guest observed on: ${entry.guestNode}',
                          )
                        else if (job.source case final source?)
                          Text('Stored source marker: $source'),
                        if (job.removal case final removal?)
                          Text('Marked for ${removal.name} removal')
                        else if (job.disabled case final disabled?)
                          Text(
                            'Disable flag: ${disabled ? 'set' : 'explicitly off'}',
                          ),
                      ],
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scope == null
                        ? 'Replication configuration'
                        : 'Node replication dependencies',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  if (scope != null && current)
                    Text('Selected node: ${scope.node}'),
                  if (scope != null)
                    const Text(
                      'Compares visible configuration with a separate inventory observation. It does not show active transfers, replica availability, or whether maintenance is safe.',
                    ),
                  if (scope == null)
                    const Text(
                      'Visible jobs only. These settings do not show when replication last ran, whether it succeeded, or whether a guest can be recovered.',
                    ),
                  const SizedBox(height: 12),
                  if (!current)
                    MessageCard(
                      text: scope != null
                          ? 'This node review expired. Return to the node and reopen Maintenance review.'
                          : _covered
                          ? 'This view expired. Reopen replication configuration.'
                          : 'The connection changed. Reopen replication configuration.',
                    )
                  else if (_loading)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Reading replication configuration',
                    )
                  else if (_error case final error?)
                    MessageCard(text: error)
                  else if (result != null) ...[
                    if (result.overLimit)
                      const MessageCard(
                        text:
                            'Too many records to check safely. No configuration entries are shown.',
                      )
                    else if (result.partial)
                      const MessageCard(
                        text:
                            'Partial configuration. Some fields or jobs could not be shown.',
                      )
                    else if (scope == null && result.entries.isEmpty)
                      const MessageCard(
                        text:
                            'No replication jobs were visible to this account.',
                      ),
                    if (review != null && !result.overLimit) ...[
                      if (review.placementWithheld)
                        const MessageCard(
                          text:
                              'Guest placement withheld: inventory is incomplete or exceeds the review limit.',
                        ),
                      if (review.unresolved > 0)
                        Text(
                          '${review.unresolved} other visible jobs could not be linked or ruled out.',
                        ),
                      if (review.entries.isEmpty)
                        const MessageCard(
                          text:
                              'No exact relationships were identified in the visible records. This does not rule out dependencies.',
                        ),
                    ],
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
