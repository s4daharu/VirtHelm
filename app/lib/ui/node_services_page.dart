import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_services.dart';
import 'components.dart';

class NodeServicesPage extends StatefulWidget {
  const NodeServicesPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<NodeServicesPage> createState() => _NodeServicesPageState();
}

class _NodeServicesPageState extends State<NodeServicesPage> {
  NodeServices? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.nodeServicesScope(widget.scope.node) == widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _checkScope() {
    if (_expired || _current) return;
    setState(() {
      _expired = true;
      _result = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    setState(() {
      _result = null;
      _error = null;
      _loading = true;
    });

    NodeServices? result;
    String? message;
    try {
      result = await widget.controller.inspectNodeServices(widget.scope);
      if (result == null) message = 'No current result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Permission denied. Proxmox checks Sys.Audit on this node.'
          : 'Could not read services from this node.';
    } catch (_) {
      message = 'Could not read services from this node.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _result = result;
      _error = message;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final result = current ? _result : null;
    return Scaffold(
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
            onPressed: current && !_loading ? () => unawaited(_read()) : null,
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
                      Text(
                        widget.scope.node,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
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
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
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
