import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/sdn_inventory.dart';
import 'components.dart';

typedef _SdnResult = ({SdnInventoryList? rows, String? message});

class SdnInventoryPage extends StatefulWidget {
  const SdnInventoryPage({
    super.key,
    required this.controller,
    required this.session,
    this.mode = SdnViewMode.running,
  });

  final AppController controller;
  final ClusterObservationSession session;
  final SdnViewMode mode;

  @override
  State<SdnInventoryPage> createState() => _SdnInventoryPageState();
}

class _SdnInventoryPageState extends State<SdnInventoryPage> {
  final _results = <SdnListKind, _SdnResult>{};
  bool _loading = false;
  bool _expired = false;

  bool get _pending => widget.mode == SdnViewMode.pending;

  bool get _current =>
      !_expired && widget.controller.sdnInventorySession == widget.session;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkSession);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkSession);
    super.dispose();
  }

  void _checkSession() {
    if (_current || _expired) return;
    setState(() {
      _expired = true;
      _loading = false;
      _results.clear();
    });
  }

  Future<_SdnResult> _readKind(SdnListKind kind) async {
    try {
      final rows = await widget.controller.inspectSdnInventoryList(
        widget.session,
        kind,
        mode: widget.mode,
      );
      return (
        rows: rows,
        message: rows == null ? 'No current result is available.' : null,
      );
    } on PveFailure catch (error) {
      return (
        rows: null,
        message: error.status == 403
            ? 'Proxmox denied access to this list.'
            : 'This list could not be read from Proxmox.',
      );
    } catch (_) {
      return (rows: null, message: 'This list could not be read from Proxmox.');
    }
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    setState(() {
      _loading = true;
      _results.clear();
    });
    await Future.wait(
      SdnListKind.values.map((kind) async {
        final result = await _readKind(kind);
        if (mounted && _current) setState(() => _results[kind] = result);
      }),
    );
    if (!mounted || !_current) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    return Scaffold(
      appBar: AppBar(
        title: Text(_pending ? 'Pending SDN' : 'SDN inventory'),
        actions: [
          IconButton(
            tooltip: _pending ? 'Reload pending SDN' : 'Reload SDN inventory',
            onPressed: _current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: CustomScrollView(
            key: Key(_pending ? 'sdn-pending-list' : 'sdn-inventory-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SectionHeading(
                        title: _pending
                            ? 'Unapplied changes'
                            : 'Applied configuration',
                        trailing: 'READ ONLY',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _pending
                            ? 'Proxmox reports these changes as not applied. Nothing can be applied or discarded here.'
                            : 'This is the applied configuration reported by Proxmox, not a network reachability check.',
                      ),
                      if (!_pending && _current)
                        OutlinedButton.icon(
                          key: const Key('open-sdn-pending'),
                          icon: const Icon(Icons.fact_check_outlined),
                          label: const Text('Review pending changes'),
                          onPressed: () {
                            if (!_current) return;
                            unawaited(
                              Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => SdnInventoryPage(
                                    controller: widget.controller,
                                    session: widget.session,
                                    mode: SdnViewMode.pending,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      const SizedBox(height: 8),
                      const Text(
                        'Your token may only see part of the inventory.',
                      ),
                      const SizedBox(height: 12),
                      if (!_current)
                        const MessageCard(
                          text:
                              'The connection changed. Reopen SDN inventory from Cluster status.',
                        ),
                    ],
                  ),
                ),
              ),
              if (current)
                for (final kind in SdnListKind.values)
                  ..._section(kind, _results[kind]),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _section(SdnListKind kind, _SdnResult? result) {
    final rows = result?.rows;
    final zoneList = kind == SdnListKind.zones;
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeading(title: zoneList ? 'Zones' : 'Virtual networks'),
              if (result == null)
                const Text('Reading this list…')
              else if (result.message case final message?)
                MessageCard(text: message)
              else if (rows?.overLimit == true)
                const MessageCard(
                  text: 'Too many rows to verify this list. No entries shown.',
                )
              else if (rows?.entries.isEmpty == true)
                MessageCard(
                  text: _pending
                      ? (zoneList
                            ? 'No readable pending zone changes returned.'
                            : 'No readable pending virtual network changes returned.')
                      : (zoneList
                            ? 'No readable zones returned.'
                            : 'No readable virtual networks returned.'),
                ),
              if (rows?.partial == true && rows?.overLimit != true)
                const Text(
                  'Partial list. Some entries were unreadable, ambiguous or outside the display limit.',
                ),
            ],
          ),
        ),
      ),
      if (rows != null)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          sliver: SliverList.builder(
            itemCount: rows.entries.length,
            itemBuilder: (context, index) {
              final entry = rows.entries[index];
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        _pending
                            ? switch (entry.change) {
                                SdnPendingChange.added => 'Pending addition',
                                SdnPendingChange.edited => 'Pending edit',
                                SdnPendingChange.removed =>
                                  zoneList
                                      ? 'Pending removal'
                                      : 'Pending removal or move out of view',
                                null => 'Change not reported',
                              }
                            : zoneList
                            ? 'Type: ${entry.zoneType?.toUpperCase() ?? 'Not reported'}'
                            : 'Reported zone: ${entry.zone}',
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
    ];
  }
}
