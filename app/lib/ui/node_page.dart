import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_cpu_pressure.dart';
import '../core/node_history_comparison.dart';
import 'ceph_inventory_page.dart';
import 'components.dart';
import 'history_comparison_ui.dart';
import 'infrastructure_detail_frame.dart';
import 'inventory_presentation.dart';
import 'node_brief.dart';
import 'node_certificates_page.dart';
import 'node_clock_page.dart';
import 'node_cpu_pressure_page.dart';
import 'node_disks_page.dart';
import 'node_firewall_page.dart';
import 'node_interfaces_page.dart';
import 'node_maintenance_page.dart';
import 'node_services_page.dart';
import 'node_versions_page.dart';
import 'node_workloads_page.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';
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

/// Bound to one explicit primary history read and its adopted node roster.
final class _LoadedCpuObservation {
  _LoadedCpuObservation({
    required this.inventory,
    required this.session,
    required this.series,
    required this.timeframe,
    required this.readAt,
  });

  final Inventory inventory;
  final ForegroundReadSession session;
  final NodeMetricSeries series;
  final NodeMetricTimeframe timeframe;
  final DateTime readAt;
  late final NodeCpuPressureReview report = NodeCpuPressureReview.evaluate(
    series: series,
    timeframe: timeframe,
    readAt: readAt,
  );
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

  ForegroundReadSession? _historySession;
  int _historyEpoch = 0;
  _LoadedCpuObservation? _cpuObservation;
  final _cpuReviewChanges = ValueNotifier(0);
  var _inspectionOwner = MaintenanceReviewOwner();

  ForegroundReadSession? get _currentHistorySession =>
      widget.controller.nodeHistorySession(
        profileId: widget.profileId,
        generation: widget.generation,
        node: widget.node.name,
      );

  bool get _hasHistorySession =>
      _historySession != null && _historySession == _currentHistorySession;

  @override
  void initState() {
    super.initState();
    widget.controller.rememberVisibleResource(
      context,
      widget.node,
      profileId: widget.profileId,
      generation: widget.generation,
    );
    widget.controller.addListener(_checkHistoryScope);
  }

  @override
  void didUpdateWidget(covariant NodePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_checkHistoryScope);
      widget.controller.addListener(_checkHistoryScope);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.profileId != widget.profileId ||
        oldWidget.generation != widget.generation ||
        oldWidget.node.name != widget.node.name) {
      _inspectionOwner.dispose();
      _inspectionOwner = MaintenanceReviewOwner();
      _clearHistory();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkHistoryScope);
    _inspectionOwner.dispose();
    _cpuReviewChanges.dispose();
    super.dispose();
  }

  void _clearHistory() {
    _retireCpuObservation();
    _historySession = null;
    _historyEpoch++;
    loadingMetrics = false;
    metricSeries = null;
    metricError = null;
    comparisonLoading = false;
    comparisonPeer = null;
    comparisonSeries = null;
    comparisonInventory = null;
    comparisonError = null;
  }

  void _checkHistoryScope() {
    if (_historySession != null && !_hasHistorySession) {
      setState(_clearHistory);
    } else if (_cpuObservation case final observation?) {
      if (!_cpuObservationCurrent(observation)) _retireCpuObservation();
    }
  }

  Inventory? _currentCpuInventory(String node) {
    final controller = widget.controller;
    final inventory = controller.inventory;
    if (inventory == null ||
        inventory.nodes.length > 1024 ||
        inventory.malformedGuestRecords != 0 ||
        controller.inventoryWarning != null ||
        controller.refreshing ||
        !controller.isInventoryFresh ||
        !Node.isExactTargetName(node)) {
      return null;
    }
    final match = inventory.nodes
        .where((row) => row.name.trim().toLowerCase() == node.toLowerCase())
        .take(2);
    return match.length == 1 && match.single.name == node ? inventory : null;
  }

  bool _cpuObservationCurrent(_LoadedCpuObservation observation) =>
      mounted &&
      !loadingMetrics &&
      identical(_cpuObservation, observation) &&
      identical(metricSeries, observation.series) &&
      observation.timeframe == metricTimeframe &&
      _currentHistorySession == observation.session &&
      identical(_currentCpuInventory(widget.node.name), observation.inventory);

  void _retireCpuObservation() {
    if (_cpuObservation == null) return;
    _cpuObservation = null;
    // Retire immediately for callbacks; notify any opened overlay after this
    // frame so a source widget update never marks another route during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cpuReviewChanges.value++;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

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
    final session = _currentHistorySession;
    if (loadingMetrics ||
        comparisonLoading ||
        session == null ||
        node == null) {
      return;
    }
    final epoch = _historyEpoch;
    final timeframe = metricTimeframe;
    final cpuInventory = _currentCpuInventory(node.name);
    bool current() => mounted && _historyEpoch == epoch && _hasHistorySession;
    setState(() {
      _retireCpuObservation();
      _historySession = session;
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
        timeframe: timeframe,
      );
      if (!current()) return;
      setState(() {
        metricSeries = result;
        if (result == null) {
          metricError =
              'Node performance data is no longer current. Refresh and try again.';
        } else if (cpuInventory != null &&
            metricTimeframe == timeframe &&
            identical(cpuInventory, _currentCpuInventory(node.name))) {
          _cpuObservation = _LoadedCpuObservation(
            inventory: cpuInventory,
            session: session,
            series: result,
            timeframe: timeframe,
            readAt: DateTime.now().toUtc(),
          );
        }
      });
    } on PveFailure catch (error) {
      if (!current()) return;
      setState(() {
        metricSeries = null;
        metricError = error.message;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        metricSeries = null;
        metricError = 'Could not load node performance history.';
      });
    } finally {
      if (current()) {
        setState(() => loadingMetrics = false);
      }
    }
  }

  void selectMetricTimeframe(NodeMetricTimeframe value) {
    if (value == metricTimeframe || loadingMetrics || comparisonLoading) return;
    setState(() {
      _retireCpuObservation();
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
      _hasHistorySession &&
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
    if (!_hasHistorySession ||
        loadingMetrics ||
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
    final epoch = _historyEpoch;
    bool current() => mounted && _historyEpoch == epoch && _hasHistorySession;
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
      if (!current()) return;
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
      if (!current()) return;
      setState(() => comparisonError = error.message);
    } catch (_) {
      if (!current()) return;
      setState(() => comparisonError = 'Could not load peer node history.');
    } finally {
      if (current()) {
        setState(() => comparisonLoading = false);
      }
    }
  }

  Future<void> _chooseComparisonPeer(
    BuildContext pickerContext,
    NodeMetricSeries primary,
  ) async {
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
    if (!pickerContext.mounted || !canChoose()) return;
    final peers = _comparisonPeers();
    if (peers.isEmpty) return;
    peers.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final picked = await showHistoryPeerPicker<Node>(
      context: pickerContext,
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
    return NodeBriefRow(
      key: const Key('node-history-comparison'),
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
            Builder(
              builder: (pickerContext) => OutlinedButton.icon(
                key: const Key('node-comparison-peer'),
                onPressed: loadingMetrics || comparisonLoading
                    ? null
                    : () => _chooseComparisonPeer(pickerContext, primary),
                icon: const Icon(Icons.manage_search_rounded),
                label: Text(selected ?? 'Choose peer node'),
              ),
            ),
            const SizedBox(height: 6),
            FilledButton.tonal(
              key: const Key('load-node-comparison'),
              onPressed: selected == null || loadingMetrics || comparisonLoading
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
            SectionHeading(title: '${result.sampleCount} matched RRD samples'),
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
      NodeBriefMasthead(
        key: const Key('watch-node-masthead'),
        name: node?.name ?? widget.node.name,
        status: StatusChip(
          status: node?.status ?? 'unavailable',
          lastObserved: node != null && !widget.controller.isInventoryFresh,
        ),
        details: [
          if (widget.controller.inventory != null)
            Text(
              '${widget.controller.isInventoryFresh ? 'Last refreshed' : 'Last observed'} '
              '${formatAge(widget.controller.inventory!.fetchedAt)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (widget.controller.inventoryNotice case final notice?)
            Text(
              notice,
              style: TextStyle(
                color: scheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          if (node == null)
            const Text(
              'This node is no longer present in the current inventory.',
            ),
        ],
      ),
      const SizedBox(height: 16),
      SectionHeading(
        title: widget.controller.utilizationLabel(hasTarget: node != null),
      ),
      const SizedBox(height: 8),
      NodeBriefMetric(
        label: 'CPU',
        value: formatPercent(node?.cpu),
        fraction: node?.cpu,
      ),
      NodeBriefMetric(
        label: 'Memory',
        value: '${formatBytes(node?.mem)} / ${formatBytes(node?.maxMem)}',
        fraction:
            node != null &&
                node.maxMem != null &&
                node.maxMem! > 0 &&
                node.mem != null
            ? node.mem! / node.maxMem!
            : null,
      ),
      NodeBriefMetric(
        label: 'Uptime',
        value: formatUptime(node?.uptime),
        showTrack: false,
      ),
      if (_workloadEntry(node) case final Widget entry) ...[
        const SizedBox(height: 12),
        entry,
      ],
      if (node != null) ...[
        const SizedBox(height: 12),
        Builder(
          builder: (tabContext) => OutlinedButton.icon(
            key: const Key('node-inspect-shortcut'),
            icon: const Icon(Icons.find_in_page_outlined),
            label: const Text('Inspect node'),
            onPressed: () {
              if (!_currentSession || currentNode() == null) return;
              DefaultTabController.of(tabContext).animateTo(2);
            },
          ),
        ),
      ],
    ],
  );

  Widget? _workloadEntry(Node? node) {
    if (node == null) return null;
    final controller = widget.controller;
    final profileId = widget.profileId;
    final generation = widget.generation;
    NodeObservationScope? readScope() => controller.nodeWorkloadScope(
      profileId: profileId,
      generation: generation,
      node: node.name,
    );
    final scope = readScope();
    if (scope == null) return null;
    return OutlinedButton.icon(
      key: const Key('open-node-workloads'),
      icon: const Icon(Icons.view_list_outlined),
      label: const Text('Browse workloads'),
      onPressed: () {
        if (!mounted ||
            widget.controller != controller ||
            readScope() != scope) {
          return;
        }
        Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => NodeWorkloadsPage(
              controller: controller,
              profileId: profileId,
              generation: generation,
              node: node.name,
            ),
          ),
        );
      },
    );
  }

  Widget? _inspectionTile<S extends Object>({
    required String id,
    required String title,
    required IconData icon,
    required S? Function() readScope,
    required Widget Function(S scope) page,
    Route<void> Function(WidgetBuilder)? route,
    bool Function()? mayOpen,
  }) {
    final scope = readScope();
    if (scope == null) return null;
    return ListTile(
      key: ValueKey(id),
      leading: Icon(icon),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () {
        if (!mounted ||
            mayOpen?.call() == false ||
            !_currentSession ||
            readScope() != scope) {
          return;
        }
        Widget builder(BuildContext _) => page(scope);
        Navigator.of(context).push<void>(
          route?.call(builder) ?? MaterialPageRoute<void>(builder: builder),
        );
      },
    );
  }

  List<Widget> _inspectionSection(String title, List<Widget?> tools) {
    final visible = tools.whereType<Widget>().toList();
    if (visible.isEmpty) return const [];
    return [
      SectionHeading(title: title),
      const SizedBox(height: 4),
      for (final tool in visible)
        NodeBriefRow(padding: EdgeInsets.zero, child: tool),
      const SizedBox(height: 14),
    ];
  }

  Widget _inspectTab(BuildContext inspectionContext, Node? node) {
    final controller = widget.controller;
    final name = node?.name;
    final inspectionOwner = _inspectionOwner;
    final sourceTabs = DefaultTabController.maybeOf(inspectionContext);
    const sourceTabIndex = 2;
    final sections = name == null
        ? const <Widget>[]
        : [
            ..._inspectionSection('System', [
              if (sourceTabs != null)
                _inspectionTile(
                  id: 'open-node-services',
                  title: 'Services',
                  icon: Icons.monitor_heart_outlined,
                  readScope: () => controller.nodeServicesScope(name),
                  mayOpen: () =>
                      inspectionOwner.isCurrent &&
                      inspectionContext.mounted &&
                      sourceTabs.index == sourceTabIndex &&
                      identical(
                        DefaultTabController.maybeOf(inspectionContext),
                        sourceTabs,
                      ) &&
                      ModalRoute.of(context)?.isCurrent == true,
                  page: (scope) => NodeServicesPage(
                    controller: controller,
                    scope: scope,
                    owner: inspectionOwner,
                    sourceTabs: sourceTabs,
                    sourceTabIndex: sourceTabIndex,
                  ),
                  route: (builder) => NodeServicesRoute(builder: builder),
                ),
              _inspectionTile(
                id: 'open-node-clock',
                title: 'Clock and time zone',
                icon: Icons.schedule_rounded,
                readScope: () => controller.nodeClockScope(name),
                page: (scope) =>
                    NodeClockPage(controller: controller, scope: scope),
              ),
              _inspectionTile(
                id: 'open-node-versions',
                title: 'Package versions',
                icon: Icons.inventory_2_outlined,
                readScope: () => controller.nodeVersionsScope(name),
                mayOpen: () =>
                    inspectionOwner.isCurrent &&
                    ModalRoute.of(context)?.isCurrent == true,
                page: (scope) => NodeVersionsPage(
                  controller: controller,
                  scope: scope,
                  ownerChanges: inspectionOwner,
                  ownerCurrent: () => inspectionOwner.isCurrent,
                ),
                route: (builder) => NodeVersionsRoute(builder: builder),
              ),
              if (sourceTabs != null)
                _inspectionTile(
                  id: 'open-node-certificates',
                  title: 'Certificates',
                  icon: Icons.verified_user_outlined,
                  readScope: () => controller.nodeCertificatesScope(name),
                  mayOpen: () =>
                      inspectionOwner.isCurrent &&
                      inspectionContext.mounted &&
                      sourceTabs.index == sourceTabIndex &&
                      identical(
                        DefaultTabController.maybeOf(inspectionContext),
                        sourceTabs,
                      ) &&
                      ModalRoute.of(context)?.isCurrent == true,
                  page: (scope) => NodeCertificatesPage(
                    controller: controller,
                    scope: scope,
                    owner: inspectionOwner,
                    sourceTabs: sourceTabs,
                    sourceTabIndex: sourceTabIndex,
                  ),
                  route: (builder) => NodeCertificatesRoute(builder: builder),
                ),
              _inspectionTile(
                id: 'open-node-maintenance-review',
                title: 'Maintenance review',
                icon: Icons.fact_check_outlined,
                mayOpen: () =>
                    inspectionOwner.isCurrent &&
                    ModalRoute.of(context)?.isCurrent == true,
                readScope: () => controller.maintenanceReviewScope(name),
                page: (scope) => NodeMaintenancePage(
                  controller: controller,
                  scope: scope,
                  owner: inspectionOwner,
                ),
                route: (builder) => NodeMaintenanceRoute(builder: builder),
              ),
            ]),
            ..._inspectionSection('Storage', [
              _inspectionTile(
                id: 'open-node-disks',
                title: 'Disks',
                icon: Icons.storage_outlined,
                readScope: () => controller.nodeDisksScope(name),
                page: (scope) =>
                    NodeDisksPage(controller: controller, scope: scope),
              ),
              _inspectionTile(
                id: 'open-zfs-pools',
                title: 'ZFS pools',
                icon: Icons.layers_outlined,
                readScope: () => controller.zfsPoolScope(name),
                page: (scope) =>
                    ZfsPoolPage(controller: controller, scope: scope),
              ),
              _inspectionTile(
                id: 'open-ceph-inventory',
                title: 'Ceph details',
                icon: Icons.hub_outlined,
                readScope: () => controller.cephInventoryScope(name),
                page: (scope) =>
                    CephInventoryPage(controller: controller, scope: scope),
              ),
            ]),
            ..._inspectionSection('Network', [
              _inspectionTile(
                id: 'open-node-firewall',
                title: 'Firewall settings',
                icon: Icons.shield_outlined,
                readScope: () => controller.nodeFirewallScope(name),
                page: (scope) =>
                    NodeFirewallPage(controller: controller, scope: scope),
              ),
              _inspectionTile(
                id: 'open-node-interfaces',
                title: 'Network interfaces',
                icon: Icons.lan_outlined,
                readScope: () => controller.nodeInterfacesScope(name),
                page: (scope) =>
                    NodeInterfacesPage(controller: controller, scope: scope),
              ),
            ]),
          ];
    return _tabList(
      key: const Key('node-inspect-list'),
      children: sections.isNotEmpty
          ? sections
          : [
              MessageCard(
                text: name == null
                    ? 'This node is no longer in the current inventory.'
                    : !controller.isInventoryFresh ||
                          controller.refreshing ||
                          controller.inventoryWarning != null ||
                          node?.status != 'online'
                    ? 'Node tools need a current, online node. Refresh inventory to check again.'
                    : 'Node tools are unavailable on this connection.',
              ),
            ],
    );
  }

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
    final session = _currentHistorySession;
    final series = _hasHistorySession ? metricSeries : null;
    final cpuObservation = _cpuObservation;
    final epoch = _historyEpoch;
    final tableScope = (
      changes: widget.controller,
      isCurrent: () =>
          mounted &&
          _historyEpoch == epoch &&
          _hasHistorySession &&
          identical(metricSeries, series),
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
        NodeBriefMasthead(
          label: 'Performance history',
          name: 'Node: ${node.name}',
          details: const [
            Text(
              'Load history to read Proxmox averages. Results are not cached.',
            ),
          ],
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
            onPressed: session == null || loadingMetrics || comparisonLoading
                ? null
                : loadMetrics,
            icon: loadingMetrics
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.show_chart_rounded),
            label: Text(series == null ? 'Load history' : 'Refresh history'),
          ),
        ),
        if (cpuObservation != null &&
            _cpuObservationCurrent(cpuObservation)) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Builder(
              builder: (buttonContext) => OutlinedButton.icon(
                key: const Key('open-node-cpu-pressure'),
                onPressed: () {
                  if (!buttonContext.mounted ||
                      ModalRoute.of(buttonContext)?.isCurrent != true ||
                      DefaultTabController.maybeOf(buttonContext)?.index != 1 ||
                      !_cpuObservationCurrent(cpuObservation)) {
                    return;
                  }
                  openNodeCpuPressureReview(
                    buttonContext,
                    node: node.name,
                    changes: Listenable.merge([
                      widget.controller,
                      _cpuReviewChanges,
                    ]),
                    isCurrent: () => _cpuObservationCurrent(cpuObservation),
                    readReport: () => cpuObservation.report,
                  );
                },
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Review high CPU readings'),
              ),
            ),
          ),
        ],
        if (session == null)
          const Text('Reconnect or refresh the overview to load history.'),
        if (_hasHistorySession && metricError != null) ...[
          const SizedBox(height: 10),
          Text(
            metricError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (series != null) ...[
          const SizedBox(height: 10),
          Text(
            '${series.points.length} usable samples'
            '${series.malformedRecords > 0 ? ' • ${series.malformedRecords} malformed ignored' : ''}'
            '${series.truncated ? ' • response truncated locally' : ''}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_comparisonPeers().isNotEmpty || comparisonPeer != null) ...[
            const SizedBox(height: 8),
            _comparisonCard(series),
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
  Widget build(BuildContext context) => WatchBriefTheme(
    child: AnimatedBuilder(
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
            (Key('node-inspect-tab'), 'Inspect'),
          ],
          refresh: widget.controller.refresh,
          pages: [
            _overviewTab(node, scheme),
            _metricsTab(node),
            Builder(builder: (ctx) => _inspectTab(ctx, node)),
          ],
        );
      },
    ),
  );
}
