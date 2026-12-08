import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/zfs_pools.dart';
import '../core/models.dart';
import 'components.dart';

class ZfsPoolPage extends StatefulWidget {
  const ZfsPoolPage({super.key, required this.controller, required this.scope});

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<ZfsPoolPage> createState() => _ZfsPoolPageState();
}

class _ZfsPoolPageState extends State<ZfsPoolPage> {
  ZfsPoolList? _status;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.zfsPoolScope(widget.scope.node) == widget.scope;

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
    if (_current || _expired) return;
    setState(() {
      _expired = true;
      _status = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    setState(() {
      _status = null;
      _error = null;
      _loading = true;
    });
    ZfsPoolList? response;
    String? message;
    try {
      response = await widget.controller.inspectZfsPools(widget.scope);
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'This token cannot read ZFS pools. Proxmox checks Sys.Audit on /.'
          : 'Could not read ZFS pools from this node.';
    } catch (_) {
      message = 'Could not read ZFS pools from this node.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _status = response;
      _error =
          message ??
          (response == null ? 'No current observation is available.' : null);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _current ? _status : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('ZFS pools'),
        actions: [
          IconButton(
            tooltip: 'Reload ZFS pools',
            onPressed: _current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: CustomScrollView(
            key: const Key('zfs-pools-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeading(
                        title: 'Pool health and capacity',
                        trailing: 'READ ONLY',
                      ),
                      const SizedBox(height: 8),
                      if (_current) Text('Node: ${widget.scope.node}'),
                      const Text(
                        'Raw pool capacity is not the space available to a dataset or a backup.',
                      ),
                      const SizedBox(height: 12),
                      if (!_current)
                        const MessageCard(
                          text:
                              'This node is no longer current. Refresh inventory and reopen ZFS pools.',
                        )
                      else if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading ZFS pools',
                        )
                      else if (_error != null)
                        MessageCard(text: _error!)
                      else if (status != null) ...[
                        if (status.overLimit)
                          const MessageCard(
                            text:
                                'Too many ZFS pools to verify. No entries shown.',
                          )
                        else if (status.pools.isEmpty)
                          const MessageCard(
                            text: 'No readable ZFS pools were returned.',
                          ),
                        if (status.partial && !status.overLimit)
                          const Text(
                            'Partial list. Some pool entries were unreadable, ambiguous or outside the display limit.',
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (status != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: status.pools.length,
                    itemBuilder: (context, index) {
                      final pool = status.pools[index];
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pool.name,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Text(
                                'Reported health: ${pool.health ?? 'Not reported'}',
                              ),
                              if (pool.size != null && pool.allocated != null)
                                Text(
                                  'Allocated: ${formatBytes(pool.allocated)} of ${formatBytes(pool.size)} raw',
                                )
                              else
                                const Text(
                                  'Capacity not reported or inconsistent',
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
      ),
    );
  }
}
