import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/cluster_status.dart';
import '../core/ha_status.dart';
import '../core/models.dart';
import 'components.dart';

typedef _Read<T> = ({T? value, String? issue});

class NodeMaintenancePage extends StatefulWidget {
  const NodeMaintenancePage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final MaintenanceReviewScope scope;

  @override
  State<NodeMaintenancePage> createState() => _NodeMaintenancePageState();
}

class _NodeMaintenancePageState extends State<NodeMaintenancePage> {
  _Read<ClusterStatusObservation>? _cluster;
  _Read<HaStatusObservation>? _ha;
  DateTime? _reviewedAt;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.maintenanceReviewScope(widget.scope.node) ==
          widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_inventoryChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_inventoryChanged);
    super.dispose();
  }

  void _inventoryChanged() {
    if (_expired) return;
    setState(() {
      if (!_current) {
        _expired = true;
        _cluster = null;
        _ha = null;
        _reviewedAt = null;
        _loading = false;
      }
    });
  }

  Future<_Read<T>> _read<T>(Future<T?> Function() read) async {
    try {
      final value = await read();
      return (
        value: value,
        issue: value == null ? 'No current observation available.' : null,
      );
    } on PveFailure catch (error) {
      return (
        value: null,
        issue: error.status == 403
            ? 'Access denied for this connection.'
            : 'Could not read this observation.',
      );
    } catch (_) {
      return (value: null, issue: 'Could not read this observation.');
    }
  }

  Future<void> _load() async {
    if (!_current || _loading) return;
    final requestedAt = DateTime.now();
    setState(() {
      _loading = true;
      _cluster = null;
      _ha = null;
      _reviewedAt = requestedAt;
    });
    final cluster =
        _read(
          () => widget.controller.inspectClusterStatus(widget.scope.session),
        ).then((result) {
          if (mounted && _current) setState(() => _cluster = result);
        });
    final ha =
        _read(
          () => widget.controller.inspectHaStatus(widget.scope.session),
        ).then((result) {
          if (mounted && _current) setState(() => _ha = result);
        });
    await Future.wait([cluster, ha]);
    if (!mounted || !_current) return;
    setState(() => _loading = false);
  }

  String _utcStamp(DateTime time) =>
      '${time.toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ')} UTC';

  Widget _card(String title, List<String> lines) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeading(title: title),
          for (final line in lines) ...[const SizedBox(height: 6), Text(line)],
        ],
      ),
    ),
  );

  List<String> _quorum() {
    final status = _cluster?.value;
    if (status == null) return [_cluster?.issue ?? 'Not read yet.'];
    if (status.overLimit) {
      return ['Too many cluster entries to verify membership or quorum.'];
    }
    final members = status.nodes.where(
      (entry) => entry.name == widget.scope.node,
    );
    final online = members.firstOrNull?.online;
    return [
      switch (status.quorum) {
        ClusterQuorumState.quorate => 'Server reports quorum.',
        ClusterQuorumState.notQuorate => 'Server reports no quorum.',
        ClusterQuorumState.notReported => 'Quorum not reported.',
        ClusterQuorumState.conflicting => 'Conflicting quorum records.',
      },
      if (members.isEmpty)
        'This node was not reported in readable membership.'
      else
        switch (online) {
          true => 'This node was reported online in membership.',
          false => 'This node was reported offline in membership.',
          null => 'This node’s membership state was not reported.',
        },
      if (status.incomplete) 'Membership evidence is partial.',
    ];
  }

  List<String> _maintenance() {
    final status = _ha?.value;
    if (status == null) return [_ha?.issue ?? 'Not read yet.'];
    if (status.overLimit) return ['Too many HA entries to verify.'];
    final local = status.entries
        .where(
          (entry) =>
              entry.kind == HaEntryKind.localManager &&
              entry.node == widget.scope.node,
        )
        .firstOrNull;
    String flag(bool? value) => switch (value) {
      true => 'Yes',
      false => 'No',
      null => 'Not reported',
    };
    return [
      if (local == null)
        'No readable local HA manager entry for this node.'
      else ...[
        'Maintenance requested: ${flag(local.maintenanceRequested)}',
        'Maintenance request queued: ${flag(local.maintenanceQueued)}',
      ],
      if (status.omittedRows > 0 || status.truncated) 'HA evidence is partial.',
      'These flags do not confirm that maintenance has started or ended.',
    ];
  }

  @override
  Widget build(BuildContext context) {
    final workload = _current
        ? widget.controller.maintenanceWorkloads(widget.scope)
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          MediaQuery.textScalerOf(context).scale(20) >= 30
              ? 'Maintenance'
              : 'Maintenance review',
        ),
        actions: [
          IconButton(
            tooltip: 'Reload maintenance evidence',
            onPressed: _current && !_loading ? () => unawaited(_load()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            key: const Key('maintenance-review-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (workload == null)
                const MessageCard(
                  text:
                      'This review is no longer current. Return to the node '
                      'and reopen Maintenance review after inventory is ready.',
                )
              else ...[
                SectionHeading(title: widget.scope.node, trailing: 'READ ONLY'),
                const SizedBox(height: 8),
                const Text(
                  'This review does not establish maintenance readiness. '
                  'Check the effect on quorum, workload evacuation and '
                  'recovery in Proxmox before taking action.',
                ),
                const SizedBox(height: 12),
                _card('Visible workloads', [
                  'Running: ${workload.running} · Stopped: ${workload.stopped} '
                      '· Other or unknown: ${workload.other}',
                  'Inventory observed ${_utcStamp(workload.observedAt)}. '
                      'Templates are excluded; access may hide workloads.',
                ]),
                if (_reviewedAt case final time?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('Cluster and HA requested ${_utcStamp(time)}.'),
                  ),
                _card(
                  'Cluster quorum and membership',
                  _loading && _cluster == null
                      ? ['Reading cluster evidence…']
                      : _quorum(),
                ),
                _card(
                  'HA maintenance flags',
                  _loading && _ha == null
                      ? ['Reading HA evidence…']
                      : _maintenance(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
