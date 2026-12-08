import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_interfaces.dart';
import 'components.dart';

class NodeInterfacesPage extends StatefulWidget {
  const NodeInterfacesPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<NodeInterfacesPage> createState() => _NodeInterfacesPageState();
}

class _NodeInterfacesPageState extends State<NodeInterfacesPage> {
  NodeInterfaces? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.nodeInterfacesScope(widget.scope.node) == widget.scope;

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

    NodeInterfaces? result;
    String? message;
    try {
      result = await widget.controller.inspectNodeInterfaces(widget.scope);
      if (result == null) message = 'No current result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Permission denied for this node.'
          : 'Could not read interfaces from this node.';
    } catch (_) {
      message = 'Could not read interfaces from this node.';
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
          'Node interfaces',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload node interfaces',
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
                            'This node is no longer current. Reopen Node interfaces from its overview.',
                      )
                    else ...[
                      Text(
                        widget.scope.node,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Text('Not a connectivity test.'),
                      const SizedBox(height: 8),
                      if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading node interfaces',
                        )
                      else if (_error case final error?)
                        MessageCard(text: error)
                      else if (result != null) ...[
                        if (result.changes == NodeNetworkChanges.pending)
                          const MessageCard(
                            text:
                                'Pending configuration reported. Activity hidden.',
                          )
                        else if (result.changes == NodeNetworkChanges.unknown)
                          const MessageCard(
                            text: 'Pending status unclear. Activity hidden.',
                          ),
                        if (result.overLimit)
                          const MessageCard(
                            text:
                                'Too many interfaces to verify. No entries shown.',
                          )
                        else if (result.rows.isEmpty)
                          MessageCard(
                            text: result.partial
                                ? 'No readable interfaces.'
                                : 'No interfaces returned.',
                          ),
                        if (result.partial && !result.overLimit)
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

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(row.name, style: theme.textTheme.titleMedium),
                            if (row.typeLabel case final type?) Text(type),
                            if (row.active case final active?)
                              Text(
                                active
                                    ? 'Reported active'
                                    : 'Reported inactive',
                              ),
                            if (row.autoStart case final autoStart?)
                              Text(
                                autoStart
                                    ? 'Configured auto-start: Yes'
                                    : 'Configured auto-start: No',
                              ),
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
