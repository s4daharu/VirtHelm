import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_versions.dart';
import 'components.dart';

class NodeVersionsPage extends StatefulWidget {
  const NodeVersionsPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<NodeVersionsPage> createState() => _NodeVersionsPageState();
}

class _NodeVersionsPageState extends State<NodeVersionsPage> {
  NodeVersions? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.nodeVersionsScope(widget.scope.node) == widget.scope;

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
          'Package versions',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload package versions',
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
                            'This node is no longer current. Reopen Package versions from its overview.',
                      )
                    else ...[
                      Text(
                        widget.scope.node,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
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

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(row.name, style: theme.textTheme.titleMedium),
                            Text(
                              'Installed: ${row.installedVersion ?? 'Not reported'}',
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
