import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/ceph_inventory.dart';
import '../core/models.dart';
import 'components.dart';

class CephInventoryPage extends StatefulWidget {
  const CephInventoryPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<CephInventoryPage> createState() => _CephInventoryPageState();
}

class _CephInventoryPageState extends State<CephInventoryPage> {
  CephInventoryKind? _selection;
  CephInventory<CephPool>? _pools;
  CephInventory<CephOsd>? _osds;
  DateTime? _receivedAt;
  String? _error;
  bool _loading = false;
  bool _expired = false;
  final _pending = <CephInventoryKind>{};

  bool get _current =>
      !_expired &&
      widget.controller.cephInventoryScope(widget.scope.node) == widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _clearResult() {
    _pools = null;
    _osds = null;
    _error = null;
    _receivedAt = null;
  }

  void _checkScope() {
    if (_expired || _current) return;
    setState(() {
      _expired = true;
      _loading = false;
      _clearResult();
    });
  }

  Future<void> _read(CephInventoryKind kind) async {
    if (!_current || !_pending.add(kind)) return;
    setState(() {
      _selection = kind;
      _loading = true;
      _clearResult();
    });
    CephInventory<CephPool>? pools;
    CephInventory<CephOsd>? osds;
    String? error;
    try {
      switch (kind) {
        case CephInventoryKind.pools:
          pools = await widget.controller.inspectCephPools(widget.scope);
        case CephInventoryKind.osds:
          osds = await widget.controller.inspectCephOsds(widget.scope);
      }
      if (pools == null && osds == null) error = 'No current result.';
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'Permission denied. Ceph inventory requires Sys.Audit or Datastore.Audit on /.'
          : 'Ceph data is unavailable from this node.';
    } catch (_) {
      error = 'Ceph data is unavailable from this node.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _pending.remove(kind);
      if (_selection != kind) return;
      _pools = pools;
      _osds = osds;
      _error = error;
      _loading = false;
      if (error == null) _receivedAt = DateTime.now().toUtc();
    });
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final current = _current;
    final pools = current ? _pools : null;
    final osds = current ? _osds : null;
    final count = pools?.rows.length ?? osds?.rows.length ?? 0;
    final partial = pools?.partial ?? osds?.partial ?? false;
    final scanLimited = pools?.scanLimited ?? osds?.scanLimited ?? false;
    final received = current ? _receivedAt : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Ceph details',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload Ceph details',
            onPressed: current && !_loading && selection != null
                ? () => unawaited(_read(selection))
                : null,
            icon: const Icon(Icons.refresh_rounded),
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
                            'The node is no longer current. Reopen Ceph details from its overview.',
                      )
                    else ...[
                      Text(
                        'Via ${widget.scope.node}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final kind in CephInventoryKind.values)
                            ChoiceChip(
                              label: Text(
                                kind == CephInventoryKind.pools
                                    ? 'Pools'
                                    : 'OSDs',
                              ),
                              selected: selection == kind,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              onSelected: _pending.contains(kind)
                                  ? null
                                  : (selected) {
                                      if (selected) unawaited(_read(kind));
                                    },
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading Ceph details',
                        )
                      else if (_error case final message?)
                        MessageCard(text: message)
                      else if (selection != null) ...[
                        if (scanLimited)
                          const MessageCard(
                            text:
                                'Ceph response exceeds verification limits. No entries shown.',
                          )
                        else if (count == 0)
                          MessageCard(
                            text: partial
                                ? 'No readable entries.'
                                : selection == CephInventoryKind.pools
                                ? 'No pools returned.'
                                : 'No OSDs returned.',
                          ),
                        if (partial && !scanLimited)
                          const Text(
                            'Partial list: some entries were invalid, ambiguous or beyond the display limit.',
                          ),
                        if (received != null)
                          Text(
                            'Received ${received.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC',
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            if (count > 0)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.builder(
                  itemCount: count,
                  itemBuilder: (context, index) {
                    final String title;
                    final List<String> details;
                    if (pools != null) {
                      final pool = pools.rows[index];
                      title = pool.name;
                      details = [
                        'Pool ${pool.id} · ${pool.type ?? 'Type not reported'}',
                        'Used: ${pool.usedBytes == null ? 'Not reported' : formatBytes(pool.usedBytes)}',
                        'Placement groups: ${pool.placementGroups ?? 'Not reported'}',
                      ];
                    } else {
                      final osd = osds!.rows[index];
                      title = 'OSD ${osd.id}';
                      details = [
                        'Status: ${osd.status ?? 'Not reported'}',
                        'Placement: ${switch (osd.inPlacement) {
                          true => 'In',
                          false => 'Out',
                          null => 'Not reported',
                        }}',
                        ?osd.deviceClass,
                      ];
                    }
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            for (final detail in details) Text(detail),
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
