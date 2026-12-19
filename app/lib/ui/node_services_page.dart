import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/node_service_changes.dart';
import '../core/node_services.dart';
import 'app_lock_screen.dart';
import 'components.dart';
import 'node_brief.dart';
import 'node_maintenance_page.dart' show MaintenanceReviewOwner;
import 'node_service_changes_view.dart';

/// A cover retires evidence even on a same-frame push/pop.
final class NodeServicesRoute extends MaterialPageRoute<void> {
  NodeServicesRoute({required super.builder});
  VoidCallback? _onCover;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _onCover?.call();
    super.didChangeNext(nextRoute);
  }
}

class NodeServicesPage extends StatefulWidget {
  const NodeServicesPage({
    super.key,
    required this.controller,
    required this.scope,
    required this.owner,
    required this.sourceTabs,
    required this.sourceTabIndex,
  });

  final AppController controller;
  final NodeObservationScope scope;
  final MaintenanceReviewOwner owner;
  final TabController sourceTabs;
  final int sourceTabIndex;

  @override
  State<NodeServicesPage> createState() => _NodeServicesPageState();
}

class _NodeServicesPageState extends State<NodeServicesPage> {
  NodeServices? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  NodeServicesRoute? _route;
  AppLockController? _lock;
  ServiceObservation? _receipt;
  ServiceChanges? _changes;
  bool _reviewing = false;
  bool _started = false;
  bool _qualified = false;
  int _epoch = 0;

  bool get _current =>
      !_expired &&
      widget.owner.isCurrent &&
      widget.sourceTabs.index == widget.sourceTabIndex &&
      _lock?.accessible != false &&
      widget.controller.nodeServicesScope(widget.scope.node) == widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
    widget.owner.addListener(_checkScope);
    // A synchronous listener revokes on departure, even if the controller
    // returns to this tab before Flutter paints another frame.
    widget.sourceTabs.addListener(_checkScope);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = ModalRoute.of(context);
    final route = r is NodeServicesRoute ? r : null;
    if (!identical(_route, route)) {
      _route?._onCover = null;
      if (_started) _clear(retire: true);
      _route = route;
      route?._onCover = _cover;
    }
    final lock = AppLockScope.maybeOf(context);
    if (!identical(_lock, lock)) {
      _lock?.removeListener(_checkScope);
      _lock = lock;
      _lock?.addListener(_checkScope);
      if (_started) _clear(retire: true);
    }
    if (!_started) {
      _started = true;
      if (_current && route?.isCurrent == true) unawaited(_read(_epoch));
    }
  }

  @override
  void didUpdateWidget(covariant NodeServicesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_checkScope);
      widget.controller.addListener(_checkScope);
    }
    if (!identical(oldWidget.owner, widget.owner)) {
      oldWidget.owner.removeListener(_checkScope);
      widget.owner.addListener(_checkScope);
    }
    if (!identical(oldWidget.sourceTabs, widget.sourceTabs)) {
      oldWidget.sourceTabs.removeListener(_checkScope);
      widget.sourceTabs.addListener(_checkScope);
    }
    if (!identical(oldWidget.controller, widget.controller) ||
        !identical(oldWidget.owner, widget.owner) ||
        !identical(oldWidget.sourceTabs, widget.sourceTabs) ||
        oldWidget.sourceTabIndex != widget.sourceTabIndex ||
        oldWidget.scope != widget.scope) {
      _clear(retire: true);
    }
  }

  @override
  void dispose() {
    _route?._onCover = null;
    _lock?.removeListener(_checkScope);
    widget.owner.removeListener(_checkScope);
    widget.sourceTabs.removeListener(_checkScope);
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _redraw() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _clear({required bool retire}) {
    _epoch++;
    _receipt = null;
    _changes = null;
    _qualified = false;
    _reviewing = false;
    _loading = false;
    _result = null;
    _expired = _expired || retire;
    _error = retire ? null : 'Read interrupted. Reload node services.';
  }

  void _cover() {
    _clear(retire: false);
    _redraw();
  }

  void _checkScope() {
    if (_expired) return;
    if (!_current) {
      _clear(retire: true);
      _redraw();
    } else if ((_qualified || _receipt != null) &&
        widget.controller.nodeServicesComparisonTime(widget.scope) == null) {
      _clear(retire: false);
      _redraw();
    }
  }

  bool _action(int epoch) {
    if (!mounted || epoch != _epoch || _route?.isCurrent != true) return false;
    _checkScope();
    return epoch == _epoch && _current;
  }

  Future<void> _read(int expected) async {
    if (!_action(expected) || _loading) return;
    final ticket = ++_epoch;
    final c = widget.controller, scope = widget.scope;
    final start = c.nodeServicesComparisonTime(scope);
    final before = _receipt;
    setState(() {
      _receipt = null;
      _changes = null;
      _reviewing = false;
      _qualified = start != null;
      _result = null;
      _error = null;
      _loading = true;
    });
    NodeServices? result;
    String? message;
    try {
      result = await c.inspectNodeServices(scope);
      if (result == null) message = 'No current result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Permission denied. Proxmox checks Sys.Audit on this node.'
          : 'Could not read services from this node.';
    } catch (_) {
      message = 'Could not read services from this node.';
    }
    if (!_action(ticket)) return;
    final end = c.nodeServicesComparisonTime(scope);
    final receipt =
        result != null &&
            !result.partial &&
            !result.overLimit &&
            start != null &&
            end != null &&
            !end.isBefore(start)
        ? (node: scope.node, at: end, services: result)
        : null;
    setState(() {
      _receipt = receipt;
      _changes = before != null && receipt != null
          ? ServiceChanges.between(before, receipt)
          : null;
      _qualified = false;
      _result = result;
      _error = message;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    _checkScope();
    final epoch = _epoch;
    final current = _current;
    final changes = _changes;
    if (_reviewing && current && changes != null) {
      void closeReview() {
        if (!_action(epoch)) return;
        setState(() {
          _epoch++;
          _reviewing = false;
        });
      }

      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) closeReview();
        },
        child: NodeServiceChangesView(
          node: widget.scope.node,
          changes: changes,
          back: closeReview,
        ),
      );
    }
    final result = current ? _result : null;
    return NodeBriefScaffold(
      appBar: AppBar(
        title: const Text(
          'Node services',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload node services',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: current && !_loading
                ? () => unawaited(_read(epoch))
                : null,
          ),
        ],
      ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!current)
                      const MessageCard(
                        text:
                            'This node is no longer current. Reopen Node services from its overview.',
                      )
                    else ...[
                      NodeBriefLeafMasthead(name: widget.scope.node),
                      const SizedBox(height: 8),
                      if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading node services',
                        )
                      else if (_error case final error?)
                        MessageCard(text: error)
                      else if (result?.overLimit ?? false)
                        const MessageCard(
                          text: 'Service list is too large to review safely.',
                        )
                      else if (result != null) ...[
                        if (_changes != null)
                          OutlinedButton.icon(
                            key: const Key('review-service-changes'),
                            onPressed: () {
                              if (!_action(epoch) || _changes == null) return;
                              setState(() {
                                _epoch++;
                                _reviewing = true;
                              });
                            },
                            icon: const Icon(Icons.compare_arrows),
                            label: const Text('Review changes since last read'),
                          )
                        else if (_receipt != null)
                          const Text(
                            'Reload to compare two reads of this node.',
                          ),
                        if (result.rows.isEmpty)
                          MessageCard(
                            text: result.partial
                                ? 'No readable services.'
                                : 'No services returned.',
                          ),
                        if (result.partial)
                          const Text(
                            'Partial list: some entries were invalid, ambiguous or beyond the display limit.',
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            if (result != null)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.builder(
                  itemCount: result.rows.length,
                  itemBuilder: (context, index) {
                    final theme = Theme.of(context);
                    final row = result.rows[index];
                    final failed = row.activity == NodeServiceActivity.failed;
                    return NodeBriefRow(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(row.id, style: theme.textTheme.titleMedium),
                          Text(
                            [row.activity.label, ?row.execution].join(' · '),
                            style: failed
                                ? TextStyle(
                                    color: theme.colorScheme.error,
                                    fontWeight: FontWeight.w700,
                                  )
                                : null,
                          ),
                          if (row.unitState case final state?)
                            Text('Unit: $state'),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
