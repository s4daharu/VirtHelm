import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/cluster_status.dart';
import '../core/models.dart';
import 'ceph_status_page.dart';
import 'components.dart';
import 'ha_status_page.dart';
import 'replication_configuration_page.dart';
import 'sdn_inventory_page.dart';

class ClusterStatusPage extends StatefulWidget {
  const ClusterStatusPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final ClusterObservationSession session;

  @override
  State<ClusterStatusPage> createState() => _ClusterStatusPageState();
}

class _ClusterStatusPageState extends State<ClusterStatusPage> {
  ClusterStatusObservation? _observation;
  String? _error;
  bool _loading = false;
  bool _invalidated = false;
  bool _replicationOpen = false;

  bool get _current =>
      !_invalidated && widget.controller.clusterStatusSession == widget.session;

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
    if (!mounted || _current || _invalidated) return;
    setState(() {
      _invalidated = true;
      _observation = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    setState(() {
      _observation = null;
      _error = null;
      _loading = true;
    });
    ClusterStatusObservation? response;
    String? error;
    try {
      response = await widget.controller.inspectClusterStatus(widget.session);
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'This token cannot read cluster status. Proxmox checks Sys.Audit on /.'
          : 'Could not read cluster status from Proxmox.';
    } catch (_) {
      error = 'Could not read cluster status from Proxmox.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _observation = response;
      _error =
          error ??
          (response == null ? 'No current observation is available.' : null);
      _loading = false;
    });
  }

  Future<void> _openReplication(
    AppController controller,
    ClusterObservationSession session,
  ) async {
    if (!mounted ||
        _replicationOpen ||
        !_current ||
        !identical(widget.controller, controller) ||
        widget.session != session ||
        controller.replicationConfigurationSession != session ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _replicationOpen = true;
    try {
      await Navigator.of(context).push<void>(
        ReplicationConfigurationRoute(
          builder: (_) => ReplicationConfigurationPage(
            controller: controller,
            session: session,
          ),
        ),
      );
    } finally {
      _replicationOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final controller = widget.controller;
    final session = widget.session;
    final observation = current ? _observation : null;
    final compactTitle = MediaQuery.textScalerOf(context).scale(20) >= 30;
    return Scaffold(
      appBar: AppBar(
        title: Text(compactTitle ? 'Cluster' : 'Cluster status'),
        actions: [
          IconButton(
            tooltip: 'Reload cluster status',
            onPressed: current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: CustomScrollView(
            key: const Key('cluster-status-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeading(
                        title: 'Quorum and membership',
                        trailing: 'READ ONLY',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'A server observation, not permission or a safety check for cluster changes.',
                      ),
                      const SizedBox(height: 12),
                      if (current &&
                          widget.controller.haStatusSession == widget.session)
                        OutlinedButton.icon(
                          key: const Key('open-ha-status'),
                          onPressed: () {
                            if (!mounted ||
                                ModalRoute.of(context)?.isCurrent != true ||
                                !_current ||
                                widget.controller.haStatusSession !=
                                    widget.session) {
                              return;
                            }
                            unawaited(
                              Navigator.of(context).push<void>(
                                HaStatusRoute(
                                  builder: (_) => HaStatusPage(
                                    controller: widget.controller,
                                    session: widget.session,
                                  ),
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.monitor_heart_outlined),
                          label: const Text('High availability'),
                        ),
                      if (current &&
                          widget.controller.cephStatusSession == widget.session)
                        OutlinedButton.icon(
                          key: const Key('open-ceph-status'),
                          onPressed: () {
                            if (!_current ||
                                widget.controller.cephStatusSession !=
                                    widget.session) {
                              return;
                            }
                            unawaited(
                              Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => CephStatusPage(
                                    controller: widget.controller,
                                    session: widget.session,
                                  ),
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.storage_outlined),
                          label: const Text('Ceph status'),
                        ),
                      if (current &&
                          widget.controller.sdnInventorySession ==
                              widget.session)
                        OutlinedButton.icon(
                          key: const Key('open-sdn-inventory'),
                          onPressed: () {
                            if (!_current ||
                                widget.controller.sdnInventorySession !=
                                    widget.session) {
                              return;
                            }
                            unawaited(
                              Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => SdnInventoryPage(
                                    controller: widget.controller,
                                    session: widget.session,
                                  ),
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.lan_outlined),
                          label: const Text('SDN inventory'),
                        ),
                      if (!current)
                        const MessageCard(
                          text:
                              'The connection changed. Reopen Cluster status from Home.',
                        )
                      else if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading cluster status',
                        )
                      else if (_error != null)
                        MessageCard(text: _error!)
                      else if (observation?.overLimit == true)
                        const MessageCard(
                          text:
                              'Too many cluster entries to verify. No status shown.',
                        )
                      else if (observation != null) ...[
                        _QuorumSummary(observation: observation),
                        const SizedBox(height: 8),
                        if (observation.nodes.isEmpty)
                          const MessageCard(
                            text: 'No readable node entries were returned.',
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (current &&
                  controller.replicationConfigurationSession == session)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  sliver: SliverToBoxAdapter(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        key: const Key('open-replication-configuration'),
                        onPressed: () =>
                            unawaited(_openReplication(controller, session)),
                        icon: const Icon(Icons.copy_all_outlined),
                        label: const Text('Replication configuration'),
                      ),
                    ),
                  ),
                ),
              if (observation != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: observation.nodes.length,
                    itemBuilder: (context, index) =>
                        _NodeStatusCard(node: observation.nodes[index]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuorumSummary extends StatelessWidget {
  const _QuorumSummary({required this.observation});
  final ClusterStatusObservation observation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quorum = observation.quorum;
    final title = switch (quorum) {
      ClusterQuorumState.quorate => 'Server reports quorum',
      ClusterQuorumState.notQuorate => 'Server reports no quorum',
      ClusterQuorumState.notReported => 'Quorum not reported',
      ClusterQuorumState.conflicting => 'Conflicting quorum entries',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                color: quorum == ClusterQuorumState.notQuorate
                    ? theme.colorScheme.error
                    : null,
              ),
            ),
            const SizedBox(height: 6),
            if (observation.configuredNodes case final configured?)
              Text('Server-reported membership: $configured'),
            Text('Readable node entries: ${observation.nodes.length}'),
            if (observation.incomplete)
              const Text(
                'Partial observation. Membership or rows may be incomplete.',
              ),
            if (observation.conflictingResponders)
              const Text('Conflicting responding-node reports.'),
            if (observation.truncated)
              const Text(
                'Only entries from the first ${ClusterStatusObservation.maxRows} rows can be shown.',
              ),
            if (observation.omittedRecords > 0)
              const Text('Duplicate or unreadable entries were omitted.'),
          ],
        ),
      ),
    );
  }
}

class _NodeStatusCard extends StatelessWidget {
  const _NodeStatusCard({required this.node});
  final ClusterStatusNode node;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(node.name, style: Theme.of(context).textTheme.titleMedium),
          Text(switch (node.online) {
            true => 'Reported online',
            false => 'Reported offline',
            null => 'Online state not reported',
          }),
          if (node.responding == true) const Text('Responding node'),
        ],
      ),
    ),
  );
}
