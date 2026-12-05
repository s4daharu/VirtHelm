import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_history_comparison.dart';
import 'ceph_inventory_page.dart';
import 'components.dart';
import 'history_comparison_ui.dart';
import 'infrastructure_detail_frame.dart';
import 'inventory_presentation.dart';
import 'node_certificates_page.dart';
import 'node_disks_page.dart';
import 'node_interfaces_page.dart';
import 'node_maintenance_page.dart';
import 'node_services_page.dart';
import 'node_versions_page.dart';
import 'theme.dart';
import 'zfs_pool_page.dart';

class NodePage extends StatefulWidget {
  const NodePage({
    super.key,
    required this.controller,
    required this.node,
    required this.profileId,
    required this.generation,
  });

  final AppController controller;
  final Node node;
  final String profileId;
  final int generation;

  @override
  State<NodePage> createState() => _NodePageState();
}

class _NodePageState extends State<NodePage> {
  bool loadingMetrics = false;
  NodeMetricTimeframe metricTimeframe = NodeMetricTimeframe.hour;
  NodeMetricSeries? metricSeries;
  String? metricError;
  String? comparisonPeer;
  NodeMetricSeries? comparisonSeries;
  Inventory? comparisonInventory;
  bool comparisonLoading = false;
  String? comparisonError;

  bool get _currentSession =>
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  Node? currentNode() {
    if (!_currentSession) return null;
    final inventory = widget.controller.inventory;
    if (inventory == null) return null;
    final matches = inventory.nodes.where(
      (node) => node.name == widget.node.name,
    );
    return matches.length == 1 ? matches.single : null;
  }

  Future<void> loadMetrics() async {
    final node = currentNode();
    if (loadingMetrics ||
        comparisonLoading ||
        !_currentSession ||
        node == null) {
      return;
    }
    setState(() {
      loadingMetrics = true;
      metricError = null;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
    try {
      final result = await widget.controller.inspectNodeMetrics(
        profileId: widget.profileId,
        generation: widget.generation,
        node: node,
        timeframe: metricTimeframe,
      );
      if (!mounted || !_currentSession || currentNode() == null) return;
      setState(() {
        metricSeries = result;
        if (result == null) {
          metricError =
              'Node performance data is no longer current. Refresh and reopen this node.';
        }
      });
    } on PveFailure catch (error) {
      if (!mounted || !_currentSession) return;
      setState(() {
        metricSeries = null;
        metricError = error.message;
      });
    } catch (_) {
      if (!mounted || !_currentSession) return;
      setState(() {
        metricSeries = null;
        metricError = 'Could not load node performance history.';
      });
    } finally {
      if (mounted && _currentSession) {
        setState(() => loadingMetrics = false);
      }
    }
  }

  void selectMetricTimeframe(NodeMetricTimeframe value) {
    if (value == metricTimeframe || loadingMetrics || comparisonLoading) return;
    setState(() {
      metricTimeframe = value;
      metricSeries = null;
      metricError = null;
      comparisonPeer = null;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
  }

  bool get _comparisonTrusted =>
      _currentSession &&
      widget.controller.isInventoryFresh &&
      widget.controller.inventoryWarning == null &&
      !widget.controller.refreshing &&
      currentNode()?.status == 'online';

  List<Node> _comparisonPeers() {
    final nodes = widget.controller.inventory?.nodes;
    if (!_comparisonTrusted || nodes == null || nodes.length > 64) {
      return const [];
    }
    final counts = <String, int>{};
    for (final node in nodes) {
      counts.update(node.name.trim(), (count) => count + 1, ifAbsent: () => 1);
    }
    final name = widget.node.name;
    if (name.isEmpty ||
        name != name.trim() ||
        name.length > 200 ||
        counts[name] != 1) {
      return const [];
    }
    return nodes
        .where(
          (node) =>
              node.name != widget.node.name &&
              node.name.isNotEmpty &&
              node.name == node.name.trim() &&
              node.name.length <= 200 &&
              node.status == 'online' &&
              counts[node.name] == 1,
        )
        .toList(growable: false);
  }

  Future<void> _loadComparison() async {
    final primary = metricSeries;
    final peerName = comparisonPeer;
    final timeframe = metricTimeframe;
    final inventory = widget.controller.inventory;
    final peers = _comparisonPeers().where((node) => node.name == peerName);
    if (loadingMetrics ||
        comparisonLoading ||
        primary == null ||
        peers.length != 1 ||
        !NodeHistoryComparison.accepts(
          series: primary,
          timeframe: timeframe,
          now: DateTime.now(),
        )) {
      return;
    }
    setState(() {
      comparisonLoading = true;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
    try {
      final result = await widget.controller.inspectNodeMetrics(
        profileId: widget.profileId,
        generation: widget.generation,
        node: peers.single,
        timeframe: timeframe,
      );
      if (!mounted || !_currentSession) return;
      final stillEligible = _comparisonPeers().any(
        (node) => node.name == peerName,
      );
      setState(() {
        if (stillEligible &&
            comparisonPeer == peerName &&
            metricTimeframe == timeframe &&
            identical(primary, metricSeries) &&
            identical(inventory, widget.controller.inventory)) {
          comparisonSeries = result;
          comparisonInventory = inventory;
        }
        if (comparisonSeries == null) {
          comparisonError = 'Comparison unavailable. Refresh and try again.';
        }
      });
    } on PveFailure catch (error) {
      if (!mounted || !_currentSession) return;
      setState(() => comparisonError = error.message);
    } catch (_) {
      if (!mounted || !_currentSession) return;
      setState(() => comparisonError = 'Could not load peer node history.');
    } finally {
      if (mounted && _currentSession) {
        setState(() => comparisonLoading = false);
      }
    }
  }

  Future<void> _chooseComparisonPeer(NodeMetricSeries primary) async {
    final inventory = widget.controller.inventory;
    final timeframe = metricTimeframe;
    bool canChoose() =>
        mounted &&
        _comparisonTrusted &&
        !loadingMetrics &&
        !comparisonLoading &&
        identical(widget.controller.inventory, inventory) &&
        identical(metricSeries, primary) &&
        metricTimeframe == timeframe &&
        NodeHistoryComparison.accepts(
          series: primary,
          timeframe: timeframe,
          now: DateTime.now(),
        );
    if (!canChoose()) return;
    final peers = _comparisonPeers();
    if (peers.isEmpty) return;
    peers.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final picked = await showHistoryPeerPicker<Node>(
      context: context,
      title: 'Choose peer node',
      searchLabel: 'Node name',
      emptyLabel: 'No matching peer nodes',
      keyPrefix: 'node',
      changes: widget.controller,
      peers: peers,
      currentPeers: () => canChoose() ? _comparisonPeers().toSet() : const {},
      name: (peer) => peer.name,
      identity: (_) => null,
      choiceKey: (peer) => peer.name,
      isSelected: (peer) => peer.name == comparisonPeer,
    );
    if (!mounted ||
        picked == null ||
        !canChoose() ||
        picked.name == comparisonPeer) {
      return;
    }
    setState(() {
      comparisonPeer = picked.name;
      comparisonSeries = null;
      comparisonInventory = null;
      comparisonError = null;
    });
  }

  Widget _comparisonCard(NodeMetricSeries primary) {
    final peers = _comparisonPeers();
    final selected = peers.any((node) => node.name == comparisonPeer)
        ? comparisonPeer
        : null;
    final now = DateTime.now();
    final ready = NodeHistoryComparison.accepts(
      series: primary,
      timeframe: metricTimeframe,
      now: now,
    );
    final other = identical(comparisonInventory, widget.controller.inventory)
        ? comparisonSeries
        : null;
    final result = ready && selected != null && other != null && !loadingMetrics
        ? NodeHistoryComparison.evaluate(
            primary: primary,
            peer: other,
            timeframe: metricTimeframe,
            now: now,
          )
        : null;
    return Card(
      key: const Key('node-history-comparison'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Compare node history',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              'Compare CPU and memory percentages on matching RRD timestamps. '
              'Peer history is requested only when you choose to compare.',
            ),
            if (peers.isEmpty || !ready)
              const Text(
                'Comparison requires fresh inventory, another uniquely '
                'visible online node and complete recent history.',
              )
            else ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('node-comparison-peer'),
                onPressed: loadingMetrics || comparisonLoading
                    ? null
                    : () => _chooseComparisonPeer(primary),
                icon: const Icon(Icons.manage_search_rounded),
                label: Text(selected ?? 'Choose peer node'),
              ),
              const SizedBox(height: 6),
              FilledButton.tonal(
                key: const Key('load-node-comparison'),
                onPressed:
                    selected == null || loadingMetrics || comparisonLoading
                    ? null
                    : _loadComparison,
                child: Text(
                  comparisonLoading ? 'Loading peer…' : 'Compare history',
                ),
              ),
            ],
            if (comparisonError != null) Text(comparisonError!),
            if (other != null && result == null)
              const Text(
                'Comparison unavailable: no sufficiently matched history.',
              ),
            if (comparisonSeries != null && other == null)
              const Text(
                'Inventory changed. Compare again for current evidence.',
              ),
            if (result != null && selected != null) ...[
              const Divider(),
              SectionHeading(
                title: '${result.sampleCount} matched RRD samples',
              ),
              Text(
                'From ${matchedHistoryTime(result.first)} UTC\n'
                'To ${matchedHistoryTime(result.last)} UTC',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              HistoryComparisonReading(
                name: widget.node.name,
                role: 'This node',
                cpu: result.primaryCpu,
                memory: result.primaryMemory,
              ),
              HistoryComparisonReading(
                name: selected,
                role: 'Peer',
                cpu: result.peerCpu,
                memory: result.peerMemory,
              ),
              const Text(
                'Paired sample means only, not time-weighted utilization, '
                'absolute capacity, a forecast or a placement recommendation.',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tabList({required Key key, required List<Widget> children}) =>
      RefreshIndicator(
        onRefresh: widget.controller.refresh,
        child: ListView(
          key: key,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 30),
          children: children,
        ),
      );

  Widget _overviewTab(Node? node, ColorScheme scheme) => _tabList(
    key: const Key('node-overview-list'),
    children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ResourceIdentity(
                icon: Icons.dns_rounded,
                title: node?.name ?? widget.node.name,
                subtitle: 'Proxmox node',
                status: StatusChip(
                  status: node?.status ?? 'unavailable',
                  lastObserved:
                      node != null && !widget.controller.isInventoryFresh,
                ),
              ),
              if (widget.controller.inventory != null) ...[
                const SizedBox(height: 14),
                Text(
                  '${widget.controller.isInventoryFresh ? 'Last refreshed' : 'Last observed'} '
                  '${formatAge(widget.controller.inventory!.fetchedAt)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (widget.controller.inventoryNotice case final notice?) ...[
                const SizedBox(height: 10),
                Text(
                  notice,
                  style: TextStyle(
                    color: scheme.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (node == null) ...[
                const SizedBox(height: 8),
                const Text(
                  'This node is no longer present in the current inventory.',
                ),
              ],
            ],
          ),
        ),
      ),
      if (node != null)
        if (widget.controller.nodeServicesScope(node.name) case final scope?)
          OutlinedButton.icon(
            key: const Key('open-node-services'),
            icon: const Icon(Icons.monitor_heart_outlined),
            label: const Text('Services'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.nodeServicesScope(node.name) != scope) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => NodeServicesPage(
                    controller: widget.controller,
                    scope: scope,
                  ),
                ),
              );
            },
          ),
      if (node != null)
        if (widget.controller.nodeVersionsScope(node.name) case final scope?)
          OutlinedButton.icon(
            key: const Key('open-node-versions'),
            icon: const Icon(Icons.inventory_2_outlined),
            label: const Text('Package versions'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.nodeVersionsScope(node.name) != scope) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => NodeVersionsPage(
                    controller: widget.controller,
                    scope: scope,
                  ),
                ),
              );
            },
          ),
      if (node != null)
        if (widget.controller.nodeCertificatesScope(node.name)
            case final scope?)
          OutlinedButton.icon(
            key: const Key('open-node-certificates'),
            icon: const Icon(Icons.verified_user_outlined),
            label: const Text('Certificates'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.nodeCertificatesScope(node.name) != scope) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => NodeCertificatesPage(
                    controller: widget.controller,
                    scope: scope,
                  ),
                ),
              );
            },
          ),
      if (node != null)
        if (widget.controller.nodeInterfacesScope(node.name) case final scope?)
          OutlinedButton.icon(
            key: const Key('open-node-interfaces'),
            icon: const Icon(Icons.lan_outlined),
            label: const Text('Network interfaces'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.nodeInterfacesScope(node.name) != scope) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => NodeInterfacesPage(
                    controller: widget.controller,
                    scope: scope,
                  ),
                ),
              );
            },
          ),
      if (node != null)
        if (widget.controller.cephInventoryScope(node.name) case final scope?)
          OutlinedButton.icon(
            key: const Key('open-ceph-inventory'),
            icon: const Icon(Icons.storage_outlined),
            label: const Text('Ceph details'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.cephInventoryScope(node.name) != scope) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => CephInventoryPage(
                    controller: widget.controller,
                    scope: scope,
                  ),
                ),
              );
            },
          ),
      if (node != null)
        if (widget.controller.nodeDisksScope(node.name) case final scope?)
          OutlinedButton.icon(
            key: const Key('open-node-disks'),
            icon: const Icon(Icons.storage_outlined),
            label: const Text('Disks'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.nodeDisksScope(node.name) != scope) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => NodeDisksPage(
                    controller: widget.controller,
                    scope: scope,
                  ),
                ),
              );
            },
          ),
      if (node != null)
        if (widget.controller.zfsPoolSession(node.name) case final session?)
          OutlinedButton.icon(
            key: const Key('open-zfs-pools'),
            icon: const Icon(Icons.storage_outlined),
            label: const Text('ZFS pools'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.zfsPoolSession(node.name) != session) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => ZfsPoolPage(
                    controller: widget.controller,
                    session: session,
                    node: node.name,
                  ),
                ),
              );
            },
          ),
      if (node != null)
        if (widget.controller.maintenanceReviewSession(node.name)
            case final session?)
          OutlinedButton.icon(
            key: const Key('open-node-maintenance-review'),
            icon: const Icon(Icons.fact_check_outlined),
            label: const Text('Maintenance review'),
            onPressed: () {
              if (!_currentSession ||
                  widget.controller.maintenanceReviewSession(node.name) !=
                      session) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => NodeMaintenancePage(
                    controller: widget.controller,
                    session: session,
                    node: node.name,
                  ),
                ),
              );
            },
          ),
      const SizedBox(height: 22),
      Text(
        widget.controller.utilizationLabel(hasTarget: node != null),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 12),
      MetricBar(
        label: 'CPU',
        value: formatPercent(node?.cpu),
        fraction: node?.cpu,
        icon: Icons.memory_rounded,
      ),
      const SizedBox(height: 8),
      MetricBar(
        label: 'Memory',
        value: '${formatBytes(node?.mem)} / ${formatBytes(node?.maxMem)}',
        fraction:
            node != null &&
                node.maxMem != null &&
                node.maxMem! > 0 &&
                node.mem != null
            ? node.mem! / node.maxMem!
            : null,
        icon: Icons.storage_rounded,
      ),
      const SizedBox(height: 8),
      Card(
        child: ListTile(
          leading: const Icon(Icons.schedule_rounded),
          title: const Text('Uptime'),
          subtitle: Text(formatUptime(node?.uptime)),
        ),
      ),
    ],
  );

  Widget _metricsTab(Node? node) {
    if (node == null) {
      return _tabList(
        key: const Key('node-metrics-list'),
        children: const [
          Text(
            'Node history is unavailable because this node is not in the current inventory.',
          ),
        ],
      );
    }
    final series = metricSeries;
    final tableScope = (
      changes: widget.controller,
      isCurrent: () =>
          mounted && currentNode() != null && identical(metricSeries, series),
    );
    final points = series?.points ?? const <NodeMetricPoint>[];
    final cpuPoints = points
        .where((point) => point.cpuFraction != null)
        .toList(growable: false);
    final memoryPoints = points
        .where((point) => point.memoryFraction != null)
        .toList(growable: false);
    final cpuHistory = normalizedSamples(
      cpuPoints.map((point) => point.cpuFraction),
    );
    final memoryHistory = normalizedSamples(
      memoryPoints.map((point) => point.memoryFraction),
    );
    return _tabList(
      key: const Key('node-metrics-list'),
      children: [
        Text(
          'Performance history',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          'Node: ${node.name}\n'
          'Load history to read Proxmox averages. Results are not cached.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final timeframe in NodeMetricTimeframe.values)
              ChoiceChip(
                label: Text(timeframe.label),
                selected: metricTimeframe == timeframe,
                onSelected: loadingMetrics || comparisonLoading
                    ? null
                    : (_) => selectMetricTimeframe(timeframe),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: loadingMetrics || comparisonLoading ? null : loadMetrics,
            icon: loadingMetrics
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.show_chart_rounded),
            label: Text(
              metricSeries == null ? 'Load history' : 'Refresh history',
            ),
          ),
        ),
        if (metricError != null) ...[
          const SizedBox(height: 10),
          Text(
            metricError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (metricSeries != null) ...[
          const SizedBox(height: 10),
          Text(
            '${metricSeries!.points.length} usable samples'
            '${metricSeries!.malformedRecords > 0 ? ' • ${metricSeries!.malformedRecords} malformed ignored' : ''}'
            '${metricSeries!.truncated ? ' • response truncated locally' : ''}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_comparisonPeers().isNotEmpty || comparisonPeer != null) ...[
            const SizedBox(height: 8),
            _comparisonCard(metricSeries!),
          ],
          const SizedBox(height: 8),
          SparklineCard(
            title: 'CPU average',
            icon: Icons.memory_rounded,
            values: cpuHistory,
            timestamps: cpuPoints.map((point) => point.timestamp).toList(),
            summary: fractionRangeSummary(cpuHistory),
            axisLabel: 'CPU usage (%)',
            timeframeLabel: metricTimeframe.label,
            tableScope: tableScope,
          ),
          const SizedBox(height: 8),
          SparklineCard(
            title: 'Memory average',
            icon: Icons.storage_rounded,
            values: memoryHistory,
            timestamps: memoryPoints.map((point) => point.timestamp).toList(),
            summary: fractionRangeSummary(memoryHistory),
            axisLabel: 'Memory usage (%)',
            timeframeLabel: metricTimeframe.label,
            tableScope: tableScope,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      if (!_currentSession) {
        return Scaffold(
          appBar: AppBar(title: const Text('Node unavailable')),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Connection changed. Reopen node details from the active '
                'connection.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        );
      }

      final node = currentNode();
      final scheme = Theme.of(context).colorScheme;
      return InfrastructureDetailFrame(
        title: node?.name ?? widget.node.name,
        kind: 'node',
        sections: const [
          (Key('node-overview-tab'), 'Overview'),
          (Key('node-metrics-tab'), 'Metrics'),
        ],
        refresh: widget.controller.refresh,
        pages: [_overviewTab(node, scheme), _metricsTab(node)],
      );
    },
  );
}
