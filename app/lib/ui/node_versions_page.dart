import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/node_package_comparison.dart';
import '../core/models.dart';
import '../core/node_versions.dart';
import 'app_lock_screen.dart';
import 'components.dart';
import 'node_package_comparison_panel.dart';
import 'node_brief.dart';

/// Drop a comparison even if another route covers it and pops in one frame.
final class NodeVersionsRoute extends MaterialPageRoute<void> {
  NodeVersionsRoute({required super.builder});
  VoidCallback? _onCover;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _onCover?.call();
    super.didChangeNext(nextRoute);
  }
}

class NodeVersionsPage extends StatefulWidget {
  const NodeVersionsPage({
    super.key,
    required this.controller,
    required this.scope,
    required this.ownerCurrent,
    required this.ownerChanges,
  });

  final AppController controller;
  final NodeObservationScope scope;
  final bool Function() ownerCurrent;
  final Listenable ownerChanges;

  @override
  State<NodeVersionsPage> createState() => _NodeVersionsPageState();
}

class _NodeVersionsPageState extends State<NodeVersionsPage> {
  NodeVersions? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  NodeVersionsRoute? _route;
  AppLockController? _lock;
  int _epoch = 0;
  bool _started = false;
  bool _comparing = false;
  String? _comparisonHint;
  DateTime? _primaryAt;
  List<String> _peers = const [];
  bool get _current =>
      !_expired &&
      widget.ownerCurrent() &&
      _lock?.accessible != false &&
      widget.controller.nodeVersionsScope(widget.scope.node) == widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
    widget.ownerChanges.addListener(_ownerChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = ModalRoute.of(context);
    final route = r is NodeVersionsRoute ? r : null;
    if (!identical(_route, route)) {
      _route?._onCover = null;
      _route = route;
      route?._onCover = _cover;
    }
    final lock = AppLockScope.maybeOf(context);
    if (!identical(_lock, lock)) {
      _lock?.removeListener(_ownerChanged);
      _lock = lock;
      _lock?.addListener(_ownerChanged);
      // An access-policy replacement is not the authority that accepted
      // the first result, even when it also happens to be unlocked.
      if (_started) _retire();
    }
    if (!_started) {
      _started = true;
      if (_current) unawaited(_read(_epoch));
    }
  }

  @override
  void didUpdateWidget(covariant NodeVersionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_checkScope);
      widget.controller.addListener(_checkScope);
    }
    if (!identical(oldWidget.ownerChanges, widget.ownerChanges)) {
      oldWidget.ownerChanges.removeListener(_ownerChanged);
      widget.ownerChanges.addListener(_ownerChanged);
    }
    if (!identical(oldWidget.controller, widget.controller) ||
        !identical(oldWidget.ownerChanges, widget.ownerChanges) ||
        oldWidget.scope != widget.scope) {
      _retire();
    }
  }

  @override
  void dispose() {
    _route?._onCover = null;
    _lock?.removeListener(_ownerChanged);
    widget.ownerChanges.removeListener(_ownerChanged);
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _redraw() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _clearPair() {
    _comparing = false;
    _primaryAt = null;
    _peers = const [];
  }

  void _retire() {
    _expired = true;
    _epoch++;
    _clearPair();
    _result = null;
    _error = null;
    _loading = false;
  }

  void _ownerChanged() {
    if (_expired || (widget.ownerCurrent() && _lock?.accessible != false)) {
      return;
    }
    _retire();
    _redraw();
  }

  void _cover() {
    // The single-node list may be viewed again, but compare it only after a
    // fresh manual source read. Reject a late reply to a covered read.
    _epoch++;
    _clearPair();
    if (_loading) {
      _error = 'Read interrupted. Reload package versions.';
    } else if (_result != null) {
      _comparisonHint = 'Reload this node before comparing it again.';
    }
    _loading = false;
    _redraw();
  }

  void _checkScope() {
    if (_expired) return;
    if (!_current) {
      _retire();
      _redraw();
      return;
    }
    if (_primaryAt != null &&
        widget.controller.nodeVersionsComparisonTime(widget.scope) == null) {
      _epoch++;
      _clearPair();
      _comparisonHint = 'Refresh the node inventory before comparing again.';
      _redraw();
    }
  }

  bool _comparisonAllowed(int epoch) {
    if (!mounted ||
        _epoch != epoch ||
        _primaryAt == null ||
        _route?.isCurrent != true) {
      return false;
    }
    if (!_current) {
      _retire();
      _redraw();
      return false;
    }
    if (widget.controller.nodeVersionsComparisonTime(widget.scope) == null) {
      _epoch++;
      _clearPair();
      _comparisonHint = 'Refresh the node inventory before comparing again.';
      _redraw();
      return false;
    }
    return true;
  }

  Future<void> _read(int expected) async {
    if (!mounted ||
        expected != _epoch ||
        !_current ||
        _loading ||
        _route?.isCurrent == false) {
      return;
    }
    final epoch = ++_epoch;
    final owner = widget.controller;
    final scope = widget.scope;
    final requestedAt = owner.nodeVersionsComparisonTime(scope);
    setState(() {
      _clearPair();
      _result = null;
      _error = null;
      _comparisonHint = null;
      _loading = true;
    });
    NodeVersions? result;
    String? message;
    try {
      result = await widget.controller.inspectNodeVersions(widget.scope);
      if (result == null) message = 'No current result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Permission denied. Proxmox checks Sys.Audit on this node.'
          : 'Could not read package versions from this node.';
    } catch (_) {
      message = 'Could not read package versions from this node.';
    }
    if (!mounted || epoch != _epoch || _route?.isCurrent == false) return;
    if (!_current) {
      _retire();
      _redraw();
      return;
    }
    final at = owner.nodeVersionsComparisonTime(scope);
    final canCompare =
        result != null &&
        !result.partial &&
        !result.overLimit &&
        requestedAt != null &&
        at != null &&
        !at.isBefore(requestedAt);
    final peers = canCompare
        ? NodePackageComparison.peers(scope.observation, scope.node)
        : const <String>[];
    setState(() {
      _primaryAt = peers.isEmpty ? null : at;
      _peers = peers;
      _result = result;
      _error = message;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final result = current ? _result : null;
    final epoch = _epoch;
    final at = _primaryAt;
    if (_comparing &&
        result != null &&
        at != null &&
        _comparisonAllowed(epoch)) {
      return NodePackageComparisonPanel(
        controller: widget.controller,
        scope: widget.scope,
        primary: result,
        primaryAt: at,
        peers: _peers,
        current: () => _comparing && _comparisonAllowed(epoch),
        back: () {
          if (_epoch != epoch || !mounted) return;
          setState(() {
            _epoch++;
            _comparing = false;
          });
        },
      );
    }
    return NodeBriefScaffold(
      appBar: AppBar(
        title: const Text(
          'Package versions',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload package versions',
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
                            'This node is no longer current. Reopen Package versions from its overview.',
                      )
                    else ...[
                      NodeBriefLeafMasthead(name: widget.scope.node),
                      const Text(
                        'Selected installed Proxmox packages. Not an update check.',
                      ),
                      const SizedBox(height: 8),
                      if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading package versions',
                        )
                      else if (_error case final error?)
                        MessageCard(text: error)
                      else if (result?.overLimit ?? false)
                        const MessageCard(
                          text: 'Package list is too large to review safely.',
                        )
                      else if (result != null) ...[
                        if (_peers.isNotEmpty && _primaryAt != null)
                          OutlinedButton.icon(
                            key: const Key('compare-node-versions'),
                            onPressed: () {
                              if (_comparisonAllowed(epoch)) {
                                setState(() {
                                  _epoch++;
                                  _comparing = true;
                                });
                              }
                            },
                            icon: const Icon(Icons.compare_arrows),
                            label: const Text('Compare with another node'),
                          ),
                        if (_comparisonHint case final hint?) Text(hint),
                        if (result.runningKernel != null ||
                            result.runningManager != null) ...[
                          if (result.runningKernel case final kernel?)
                            Text('Running kernel: $kernel'),
                          if (result.runningManager case final manager?)
                            Text('Running manager: $manager'),
                          const SizedBox(height: 8),
                        ],
                        if (result.packages.isEmpty)
                          MessageCard(
                            text: result.partial
                                ? 'No readable installed packages.'
                                : 'No installed packages returned.',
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
                  itemCount: result.packages.length,
                  itemBuilder: (context, index) {
                    final theme = Theme.of(context);
                    final row = result.packages[index];

                    return NodeBriefRow(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(row.name, style: theme.textTheme.titleMedium),
                          Text(
                            'Installed: ${row.installedVersion ?? 'Not reported'}',
                          ),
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
