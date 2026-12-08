import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/ha_status.dart';
import '../core/models.dart';
import 'components.dart';

class HaStatusPage extends StatefulWidget {
  const HaStatusPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final ClusterObservationSession session;

  @override
  State<HaStatusPage> createState() => _HaStatusPageState();
}

class _HaStatusPageState extends State<HaStatusPage> {
  HaStatusObservation? _status;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired && widget.controller.haStatusSession == widget.session;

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
    HaStatusObservation? response;
    String? message;
    try {
      response = await widget.controller.inspectHaStatus(widget.session);
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'This token cannot read HA status. Proxmox checks Sys.Audit on /.'
          : 'Could not read HA status from Proxmox.';
    } catch (_) {
      message = 'Could not read HA status from Proxmox.';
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
        title: const Text('HA status'),
        actions: [
          IconButton(
            tooltip: 'Reload HA status',
            onPressed: _current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: CustomScrollView(
            key: const Key('ha-status-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeading(
                        title: 'High availability',
                        trailing: 'READ ONLY',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Reported manager and guest states may be delayed. This view does not predict failover or confirm that maintenance is safe.',
                      ),
                      const SizedBox(height: 12),
                      if (!_current)
                        const MessageCard(
                          text:
                              'The connection changed. Reopen HA status from Cluster status.',
                        )
                      else if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading HA status',
                        )
                      else if (_error != null)
                        MessageCard(text: _error!)
                      else if (status != null) ...[
                        if (status.overLimit)
                          const MessageCard(
                            text:
                                'Too many HA entries to verify. No status shown.',
                          )
                        else if (status.entries.isEmpty)
                          const MessageCard(
                            text:
                                'No readable HA manager or guest entries were returned.',
                          )
                        else
                          Text('Readable HA entries: ${status.entries.length}'),
                        if (!status.overLimit &&
                            (status.truncated || status.omittedRows > 0))
                          const Text(
                            'Partial response. Some entries were ambiguous, unreadable or outside the display limit.',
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
                    itemCount: status.entries.length,
                    itemBuilder: (context, index) =>
                        _HaEntryCard(entry: status.entries[index]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HaEntryCard extends StatelessWidget {
  const _HaEntryCard({required this.entry});

  final HaStatusEntry entry;

  @override
  Widget build(BuildContext context) {
    final title = switch (entry.kind) {
      HaEntryKind.coordinator => 'Cluster HA coordinator',
      HaEntryKind.localManager => 'Node HA manager',
      HaEntryKind.fencing => 'Fencing',
      HaEntryKind.service =>
        entry.guest!.startsWith('vm:')
            ? 'VM ${entry.guest!.substring(3)}'
            : 'Container ${entry.guest!.substring(3)}',
    };
    final observed =
        entry.observedState?.replaceAll('_', ' ') ?? 'Not reported';
    final label = switch (entry.kind) {
      HaEntryKind.fencing => 'Reported fencing state',
      HaEntryKind.service => 'Reported manager state',
      _ => null,
    };
    final stamp = entry.timestamp
        ?.toIso8601String()
        .replaceFirst('T', ' ')
        .replaceFirst('.000Z', ' UTC');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (entry.node case final node?) Text('Reported node: $node'),
            if (label != null) Text('$label: $observed'),
            if (entry.kind == HaEntryKind.service)
              Text(
                'Requested state: ${entry.requestedState ?? 'Not reported'}',
              ),
            if (entry.kind == HaEntryKind.localManager) ...[
              Text(switch (entry.maintenanceRequested) {
                true => 'Manual maintenance requested',
                false => 'No manual maintenance request reported',
                null => 'Manual maintenance request not reported',
              }),
              if (entry.maintenanceQueued == true)
                const Text('Maintenance change queued'),
            ],
            if (stamp != null) Text('Server timestamp: $stamp'),
          ],
        ),
      ),
    );
  }
}
