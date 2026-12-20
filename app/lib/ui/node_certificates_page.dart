import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/node_certificates.dart';
import 'app_lock_screen.dart';
import 'components.dart';
import 'node_brief.dart';
import 'node_maintenance_page.dart' show MaintenanceReviewOwner;
import 'node_certificate_window_view.dart';

/// A cover retires evidence even on a same-frame push/pop.
final class NodeCertificatesRoute extends MaterialPageRoute<void> {
  NodeCertificatesRoute({required super.builder});
  VoidCallback? _onCover;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _onCover?.call();
    super.didChangeNext(nextRoute);
  }
}

class NodeCertificatesPage extends StatefulWidget {
  const NodeCertificatesPage({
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
  State<NodeCertificatesPage> createState() => _NodeCertificatesPageState();
}

class _NodeCertificatesPageState extends State<NodeCertificatesPage> {
  NodeCertificates? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  NodeCertificatesRoute? _route;
  AppLockController? _lock;
  DateTime? _at;
  int? _days;
  bool _started = false;
  bool _qualified = false;
  int _epoch = 0;

  bool get _current =>
      !_expired &&
      widget.owner.isCurrent &&
      widget.sourceTabs.index == widget.sourceTabIndex &&
      _lock?.accessible != false &&
      widget.controller.nodeCertificatesScope(widget.scope.node) ==
          widget.scope;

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
    final route = r is NodeCertificatesRoute ? r : null;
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
  void didUpdateWidget(covariant NodeCertificatesPage oldWidget) {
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
    _at = null;
    _days = null;
    _qualified = false;
    _loading = false;
    _result = null;
    _expired = _expired || retire;
    _error = retire ? null : 'Read interrupted. Reload node certificates.';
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
    } else if ((_qualified || _at != null) &&
        widget.controller.nodeCertificateReviewTime(widget.scope) == null) {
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
    final start = c.nodeCertificateReviewTime(scope);
    setState(() {
      _at = null;
      _days = null;
      _qualified = start != null;
      _result = null;
      _error = null;
      _loading = true;
    });
    NodeCertificates? result;
    String? message;
    try {
      result = await c.inspectNodeCertificates(scope);
      if (result == null) message = 'No current result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Permission denied for this node.'
          : 'Could not read certificates from this node.';
    } catch (_) {
      message = 'Could not read certificates from this node.';
    }
    if (!_action(ticket)) return;
    final end = c.nodeCertificateReviewTime(scope);
    setState(() {
      _result = result;
      _at =
          start != null &&
              end != null &&
              !end.isBefore(start) &&
              result?.expiryWindow(
                    readAt: end,
                    days: CertificatePlanning.allowedDays.last,
                  ) !=
                  null
          ? end
          : null;
      _qualified = false;
      _error = message;
      _loading = false;
    });
  }

  static String _date(DateTime? value) {
    if (value == null) return 'Not reported';
    return '${value.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';
  }

  @override
  Widget build(BuildContext context) {
    _checkScope();
    final epoch = _epoch;
    final current = _current;
    final at = _at;
    final days = _days;
    if (current && at != null && days != null) {
      final report = _result?.expiryWindow(readAt: at, days: days);
      if (report != null) {
        void choose(int? next) {
          if (!_action(epoch) || !identical(at, _at)) return;
          setState(() {
            _epoch++;
            _days = next;
          });
        }

        return PopScope<void>(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) choose(null);
          },
          child: NodeCertificateWindowView(
            node: widget.scope.node,
            report: report,
            days: days,
            change: (next) => choose(next),
            back: () => choose(null),
          ),
        );
      }
    }
    final result = current ? _result : null;
    return NodeBriefScaffold(
      appBar: AppBar(
        title: const Text(
          'Node certificates',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload node certificates',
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
                            'This node is no longer current. Reopen Certificates from Node → Inspect.',
                      )
                    else ...[
                      NodeBriefLeafMasthead(name: widget.scope.node),
                      const Text(
                        'Stored certificates, not the live TLS connection.',
                      ),
                      const SizedBox(height: 8),
                      if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading node certificates',
                        )
                      else if (_error case final error?)
                        MessageCard(text: error)
                      else if (result != null) ...[
                        if (at != null)
                          OutlinedButton.icon(
                            onPressed: () {
                              if (!_action(epoch) || !identical(_at, at)) {
                                return;
                              }
                              setState(() {
                                _epoch++;
                                _days = 30;
                              });
                            },
                            icon: const Icon(Icons.date_range_outlined),
                            label: const Text('Review expiry window'),
                          ),
                        if (result.rows.isEmpty)
                          MessageCard(
                            text: result.partial
                                ? 'No readable certificates.'
                                : 'No certificate information returned.',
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

                    return NodeBriefRow(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row.kind.label,
                            style: theme.textTheme.titleMedium,
                          ),
                          Text('Expires: ${_date(row.expires)}'),
                          Text('Starts: ${_date(row.starts)}'),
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
