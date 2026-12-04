import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import 'capacity_review_section.dart';
import '../core/app_info.dart';
import '../core/foreground_notifications.dart';
import '../core/app_preferences.dart';
import '../core/guest_list_filter.dart';
import '../core/guest_saved_view.dart';
import '../core/incident_center.dart';
import '../core/models.dart';
import '../core/offline_inventory.dart';
import '../core/task_history_filter.dart';
import 'components.dart';
import 'connect_page.dart';
import 'connections_page.dart';
import 'inventory_presentation.dart';
import 'guest_page.dart';
import 'incident_center_tab.dart';
import 'lxc_create_page.dart';
import 'node_page.dart';
import 'qemu_create_page.dart';
import 'storage_page.dart';
import 'theme.dart';
import 'task_details_page.dart';

class ShellPage extends StatefulWidget {
  const ShellPage({super.key, required this.controller});
  final AppController controller;

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  late int selectedIndex;
  String? _incidentNavigationTargetHash;
  int _incidentNavigationEpoch = 0;

  @override
  void initState() {
    super.initState();
    final request = widget.controller.takeIncidentCenterNavigationRequest();
    selectedIndex = request == null ? 0 : 3;
    _incidentNavigationTargetHash = request?.targetHash;
    if (request != null) _incidentNavigationEpoch = 1;
    widget.controller.addListener(_handleControllerNavigation);
  }

  @override
  void didUpdateWidget(covariant ShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerNavigation);
      widget.controller.addListener(_handleControllerNavigation);
      _handleControllerNavigation();
    }
  }

  void _handleControllerNavigation() {
    final request = widget.controller.takeIncidentCenterNavigationRequest();
    if (request == null || !mounted) return;
    setState(() {
      selectedIndex = 3;
      _incidentNavigationTargetHash = request.targetHash;
      _incidentNavigationEpoch++;
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerNavigation);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final profile = controller.active;
    final insecure = profile?.allowInvalidCertificates == true;
    final inventory = controller.inventory;
    final textScaler = MediaQuery.textScalerOf(context);
    final compactNavigation =
        textScaler.scale(12) >= 18 ||
        (MediaQuery.sizeOf(context).width < 350 && textScaler.scale(12) >= 15);
    final compactTitle = textScaler.scale(20) >= 30;
    const labels = ['Home', 'Guests', 'Tasks', 'Incidents', 'Settings'];
    const titles = [
      'VirtHelm',
      'Guest inventory',
      'Task history',
      'Incident center',
      'App settings',
    ];
    const shortTitles = [
      'VirtHelm',
      'Inventory',
      'Task log',
      'Incidents',
      'Settings',
    ];
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: compactTitle
            ? (textScaler.scale(20) * 1.25 + 14).clamp(56.0, 84.0)
            : 56,
        titleSpacing: 16,
        title: Text(
          (compactTitle ? shortTitles : titles)[selectedIndex],
          key: const Key('shell-workspace-title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (controller.refreshing)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: 'Refreshing inventory',
                ),
              ),
            )
          else
            IconButton(
              onPressed: () => unawaited(controller.refresh()),
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Refresh inventory',
            ),
          PopupMenuButton<String>(
            tooltip: 'Switch connection',
            icon: const Icon(Icons.dns_outlined),
            onSelected: (value) {
              if (value == '__manage') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ConnectionsPage(controller: controller),
                  ),
                );
                return;
              }
              if (value == '__add') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ConnectPage(controller: controller),
                  ),
                );
                return;
              }
              for (final p in controller.profiles) {
                if (p.id == value) {
                  unawaited(controller.activate(p));
                  break;
                }
              }
            },
            itemBuilder: (context) => [
              for (final p in controller.profiles)
                PopupMenuItem(
                  value: p.id,
                  child: Row(
                    children: [
                      Icon(
                        p.id == profile?.id
                            ? Icons.check_circle
                            : Icons.dns_outlined,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${p.name}${p.allowInvalidCertificates ? ' • TLS UNVERIFIED' : ''}',
                        ),
                      ),
                    ],
                  ),
                ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: '__manage',
                child: Row(
                  children: [
                    Icon(Icons.settings_input_component_outlined, size: 18),
                    SizedBox(width: 10),
                    Flexible(child: Text('Manage connections')),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: '__add',
                child: Row(
                  children: [
                    Icon(Icons.add_circle_outline, size: 18),
                    SizedBox(width: 10),
                    Flexible(child: Text('Add connection')),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          _ConnectionStrip(
            profile: profile,
            insecure: insecure,
            freshness: controller.isDeviceOffline
                ? 'No default network'
                : profile == null || inventory == null
                ? null
                : controller.inventoryLabel,
            fresh: controller.isInventoryFresh,
          ),
          if (controller.isDeviceOffline)
            const Padding(
              key: Key('device-network-unavailable'),
              padding: EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(Icons.wifi_off_rounded),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Live actions are unavailable. Check Wi-Fi or VPN, then refresh.',
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: selectedIndex,
              children: [
                _OverviewTab(
                  controller: controller,
                  onOpenGuests: () => setState(() => selectedIndex = 1),
                  onOpenIncidents: () => setState(() => selectedIndex = 3),
                ),
                _GuestsTab(controller: controller),
                _TasksTab(
                  key: ValueKey(
                    'tasks:${profile?.id}:${controller.connectionGeneration}',
                  ),
                  controller: controller,
                ),
                IncidentCenterTab(
                  key: ValueKey(
                    'incidents:${profile?.id}:${controller.connectionGeneration}:'
                    '$_incidentNavigationEpoch',
                  ),
                  controller: controller,
                  notificationTargetHash: _incidentNavigationTargetHash,
                ),
                _SettingsTab(controller: controller),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color:
              Theme.of(context).navigationBarTheme.backgroundColor ??
              colors.surface,
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (compactNavigation)
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    labels[selectedIndex],
                    key: const Key('shell-selected-destination'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              ),
            NavigationBar(
              selectedIndex: selectedIndex,
              labelBehavior: compactNavigation
                  ? NavigationDestinationLabelBehavior.alwaysHide
                  : NavigationDestinationLabelBehavior.alwaysShow,
              height: compactNavigation ? 56 : null,
              onDestinationSelected: (value) =>
                  setState(() => selectedIndex = value),
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard_rounded),
                  label: 'Home',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.dns_outlined),
                  selectedIcon: Icon(Icons.dns_rounded),
                  label: 'Guests',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.timeline_outlined),
                  selectedIcon: Icon(Icons.timeline_rounded),
                  label: 'Tasks',
                ),
                NavigationDestination(
                  icon: Badge.count(
                    count: controller.incidents.length,
                    isLabelVisible: controller.incidents.isNotEmpty,
                    child: const Icon(Icons.notifications_outlined),
                  ),
                  selectedIcon: Badge.count(
                    count: controller.incidents.length,
                    isLabelVisible: controller.incidents.isNotEmpty,
                    child: const Icon(Icons.notifications_rounded),
                  ),
                  label: 'Incidents',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded),
                  label: 'Settings',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionStrip extends StatelessWidget {
  const _ConnectionStrip({
    required this.profile,
    required this.insecure,
    required this.freshness,
    required this.fresh,
  });

  final ConnectionProfile? profile;
  final bool insecure;
  final String? freshness;
  final bool fresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.bodySmall;
    final status = theme.extension<VirtHelmStatusColors>();
    final freshnessColor = fresh
        ? (status?.positive ?? colors.primary)
        : colors.error;
    return Container(
      key: const Key('shell-connection-context'),
      alignment: AlignmentDirectional.centerStart,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.dns_outlined,
                size: 15,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  profile?.name ?? 'No connection',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (profile?.lastServerVersion case final version?)
            Text('PVE $version', style: style),
          if (insecure)
            Text(
              'TLS UNVERIFIED',
              style: style?.copyWith(
                color: colors.error,
                fontWeight: FontWeight.w800,
              ),
            ),
          if (freshness != null)
            Text(
              freshness!,
              key: const Key('shell-inventory-freshness'),
              style: style?.copyWith(
                color: freshnessColor,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.controller,
    required this.onOpenGuests,
    required this.onOpenIncidents,
  });
  final AppController controller;
  final VoidCallback onOpenGuests;
  final VoidCallback onOpenIncidents;

  @override
  Widget build(BuildContext context) {
    final inv = controller.inventory;
    final cached = inv == null ? controller.cachedOverview : null;
    final cachedInventory = inv == null ? controller.cachedInventory : null;
    final hasCounts = inv != null || cached != null || cachedInventory != null;
    final live = controller.isInventoryFresh;
    final storageLastObserved =
        !live || controller.refreshing || controller.storageMessage != null;
    final scheme = Theme.of(context).colorScheme;
    final profileId = controller.active?.id;
    final generation = controller.connectionGeneration;
    final countGuests =
        inv?.guests.where((g) => !g.isTemplate).length ??
        cached?.totalGuests ??
        cachedInventory?.totalGuests ??
        0;
    final countRunning =
        inv?.guests.where((g) => !g.isTemplate && g.isRunning).length ??
        cached?.runningGuests ??
        cachedInventory?.runningGuests ??
        0;
    final countStopped =
        inv?.guests.where((g) => !g.isTemplate && g.isStopped).length ??
        cached?.stoppedGuests ??
        cachedInventory?.stoppedGuests ??
        0;
    final nodeOnline =
        inv?.nodes.where((n) => n.status == 'online').length ??
        cached?.onlineNodes ??
        cachedInventory?.onlineNodes ??
        0;
    return RefreshIndicator(
      onRefresh: controller.refresh,
      child: ListView(
        key: const Key('home-overview-list'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Card(
            key: const Key('home-observation-summary'),
            color: scheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    live ? Icons.monitor_heart_outlined : Icons.history_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      inv == null
                          ? cachedInventory != null
                                ? 'CACHED INVENTORY • ${formatAge(cachedInventory.fetchedAt)} • not live'
                                : cached == null
                                ? 'Waiting for live inventory'
                                : 'CACHED COUNTS • ${formatAge(cached.fetchedAt)} • not live'
                          : live
                          ? 'Updated ${formatAge(inv.fetchedAt)}'
                          : '${controller.inventoryLabel} • ${formatAge(inv.fetchedAt)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (controller.message != null) ...[
            const SizedBox(height: 14),
            Card(
              color: scheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: scheme.onErrorContainer,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        controller.message!,
                        style: TextStyle(color: scheme.onErrorContainer),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (cachedInventory != null) ...[
            const SizedBox(height: 14),
            const MessageCard(
              text:
                  'CACHED / NOT LIVE • Node and guest identity/status are last-known '
                  'display-only data. Metrics, details, task reads and every '
                  'server action require a fresh live connection.',
            ),
          ] else if (cached != null) ...[
            const SizedBox(height: 14),
            const MessageCard(
              text:
                  'Last-known counts only. Guest details and power '
                  'actions require a fresh live connection.',
            ),
          ],
          if (controller.inventoryWarning != null) ...[
            const SizedBox(height: 14),
            MessageCard(text: controller.inventoryWarning!),
          ],
          if (controller.active != null &&
              (controller.inventory != null ||
                  controller.incidents.isNotEmpty)) ...[
            const SizedBox(height: 18),
            _OverviewIncidentSummary(
              controller: controller,
              onTap: onOpenIncidents,
            ),
          ],
          const SizedBox(height: 24),
          SectionHeading(
            title: 'Infrastructure',
            trailing: live
                ? 'LIVE SNAPSHOT'
                : hasCounts
                ? 'LAST OBSERVED'
                : 'NO SNAPSHOT',
          ),
          const SizedBox(height: 12),
          _MetricGrid(
            children: [
              _MetricCard(
                title: 'Nodes online',
                value: hasCounts
                    ? '$nodeOnline / ${inv?.nodes.length ?? cached?.totalNodes ?? cachedInventory?.nodes.length ?? 0}'
                    : '—',
                icon: Icons.hub_outlined,
              ),
              _MetricCard(
                title: 'Guests total',
                value: hasCounts ? '$countGuests' : '—',
                icon: Icons.computer_outlined,
              ),
              _MetricCard(
                title: 'Running',
                value: hasCounts ? '$countRunning' : '—',
                icon: Icons.play_circle_outline,
              ),
              _MetricCard(
                title: 'Stopped',
                value: hasCounts ? '$countStopped' : '—',
                icon: Icons.pause_circle_outline,
                warning: true,
              ),
            ],
          ),
          const SizedBox(height: 24),
          SectionHeading(
            title: 'Nodes',
            trailing: inv == null
                ? ''
                : live
                ? '${inv.nodes.length} FOUND'
                : 'LAST OBSERVED',
          ),
          const SizedBox(height: 12),
          if (inv == null && cachedInventory == null)
            const MessageCard(
              text: 'Connect to load node health. Pull to refresh.',
            )
          else if (inv != null && inv.nodes.isEmpty)
            const MessageCard(
              text: 'No nodes are visible to this token. Review permissions.',
            )
          else if (inv != null)
            for (final node in inv.nodes) ...[
              Card(
                child: ListTile(
                  leading: const Icon(Icons.storage_rounded),
                  title: Text(
                    node.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: controller.showNodeMetrics
                      ? Text(
                          'CPU ${formatPercent(node.cpu)} • '
                          'RAM ${formatBytes(node.mem)} • '
                          'Uptime ${formatUptime(node.uptime)}',
                        )
                      : null,
                  trailing: StatusChip(
                    status: node.status,
                    lastObserved: !live,
                  ),
                  onTap: profileId == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => NodePage(
                              controller: controller,
                              node: node,
                              profileId: profileId,
                              generation: generation,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 8),
            ]
          else
            for (final node in cachedInventory!.nodes) ...[
              _OfflineNodeTile(node: node),
              const SizedBox(height: 8),
            ],

          const SizedBox(height: 22),
          SectionHeading(
            title: 'Storage',
            trailing: controller.storages.isEmpty
                ? ''
                : storageLastObserved
                ? 'LAST OBSERVED / INCOMPLETE'
                : '${controller.storages.length} VISIBLE',
          ),
          const SizedBox(height: 12),
          if (controller.storageMessage != null) ...[
            MessageCard(text: controller.storageMessage!),
            const SizedBox(height: 8),
          ],
          if (inv != null &&
              controller.storages.isEmpty &&
              controller.storageMessage == null)
            const MessageCard(
              text: 'No storage pools are visible to this token.',
            )
          else
            for (final storage in controller.storages) ...[
              _StorageTile(
                storage: storage,
                lastObserved: storageLastObserved,
                onTap: profileId == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => StoragePage(
                            controller: controller,
                            storage: storage,
                            profileId: profileId,
                            generation: generation,
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 8),
            ],
          if (inv != null) ...[
            const SizedBox(height: 18),
            CapacityReviewSection(
              inventory: inv,
              storages: controller.storages,
              isTrusted:
                  controller.isInventoryFresh &&
                  controller.inventoryWarning == null &&
                  controller.storageMessage == null &&
                  !controller.refreshing,
            ),
          ],
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Workloads',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: onOpenGuests,
                child: const Text('View all'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (inv != null)
            for (final guest in inv.guests.take(5)) ...[
              _GuestTile(guest: guest, controller: controller),
              const SizedBox(height: 8),
            ]
          else if (cachedInventory != null)
            for (final guest in cachedInventory.guests.take(5)) ...[
              _OfflineGuestTile(guest: guest),
              const SizedBox(height: 8),
            ],
          if (inv != null && inv.guests.isEmpty)
            const MessageCard(
              text: 'No QEMU VMs or LXC containers are visible.',
            )
          else if (inv == null &&
              cachedInventory != null &&
              cachedInventory.guests.isEmpty)
            const MessageCard(
              text: 'No cached QEMU VMs or LXC containers were visible.',
            ),
        ],
      ),
    );
  }
}

class _OverviewIncidentSummary extends StatelessWidget {
  const _OverviewIncidentSummary({
    required this.controller,
    required this.onTap,
  });

  final AppController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status =
        Theme.of(context).extension<VirtHelmStatusColors>() ??
        const VirtHelmStatusColors(
          positive: Color(0xFF087A64),
          warning: Color(0xFF9A5A12),
          error: Color(0xFFB3261E),
          neutral: Color(0xFF5F6368),
        );
    final incidents = controller.incidents;
    final critical = incidents
        .where(
          (incident) => incident.severity == CockpitIncidentSeverity.critical,
        )
        .length;
    final warning = incidents
        .where(
          (incident) => incident.severity == CockpitIncidentSeverity.warning,
        )
        .length;
    final stale = !controller.isInventoryFresh;
    return Card(
      key: const Key('overview-incident-summary'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    incidents.isEmpty
                        ? Icons.verified_outlined
                        : Icons.notifications_active_outlined,
                    size: 20,
                    color: incidents.isEmpty ? status.positive : status.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Foreground incidents',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (stale) ...[
                Text(
                  'MAY BE STALE • Confirm with a clean refresh.',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: status.warning,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (incidents.isEmpty)
                Text(
                  stale
                      ? 'No retained incidents, but live health cannot be confirmed.'
                      : 'No current node or task incidents in the foreground snapshot.',
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _IncidentCount(
                      label: 'Critical',
                      count: critical,
                      color: status.error,
                    ),
                    _IncidentCount(
                      label: 'Warnings',
                      count: warning,
                      color: status.warning,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IncidentCount extends StatelessWidget {
  const _IncidentCount({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.09),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '$count',
          style: TextStyle(
            color: color,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label,
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

class _MetricGrid extends StatelessWidget {
  const _MetricGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      final available = constraints.maxWidth;
      final largeText = MediaQuery.textScalerOf(context).scale(14) >= 23;
      final columns = !largeText && available >= 620
          ? 4
          : available >= (largeText ? 400 : 270)
          ? 2
          : 1;
      final width = (available - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.icon,
    this.warning = false,
  });
  final String title;
  final String value;
  final IconData icon;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = theme.extension<VirtHelmStatusColors>();
    final color = warning ? status?.warning ?? colors.primary : colors.primary;
    return Semantics(
      container: true,
      label: '$title: $value',
      child: ExcludeSemantics(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(icon, color: color, size: 19),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.bodySmall),
                      Text(value, style: theme.textTheme.titleLarge),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StorageTile extends StatelessWidget {
  const _StorageTile({
    required this.storage,
    required this.lastObserved,
    this.onTap,
  });
  final StoragePool storage;
  final bool lastObserved;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final usage = storage.usageFraction;
    final capacity = storage.used == null && storage.total == null
        ? 'Capacity unavailable'
        : '${formatBytes(storage.used)} / ${formatBytes(storage.total)} used';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.storage_outlined, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      storage.id,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (onTap != null) const Icon(Icons.chevron_right_rounded),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${storage.node} • ${storage.type}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 4,
                children: [
                  StatusChip(
                    status: storage.stateLabel,
                    lastObserved: lastObserved,
                  ),
                  if (usage != null)
                    Text(
                      formatPercent(usage),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(capacity, key: const Key('storage-row-capacity')),
            ],
          ),
        ),
      ),
    );
  }
}

class _OfflineNodeTile extends StatelessWidget {
  const _OfflineNodeTile({required this.node});

  final OfflineInventoryNode node;

  @override
  Widget build(BuildContext context) => Card(
    key: ValueKey('offline-node-${node.name}'),
    child: ListTile(
      leading: const Icon(Icons.history_rounded),
      title: Text(node.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: const Text('CACHED / NOT LIVE • metrics unavailable'),
      trailing: StatusChip(status: node.status, lastObserved: true),
    ),
  );
}

class _OfflineGuestTile extends StatelessWidget {
  const _OfflineGuestTile({required this.guest});

  final OfflineInventoryGuest guest;

  @override
  Widget build(BuildContext context) => Card(
    key: ValueKey('offline-guest-${guest.kind}-${guest.vmid}'),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: CircleAvatar(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
        child: Icon(
          guest.kind == 'qemu'
              ? Icons.computer_outlined
              : Icons.view_in_ar_outlined,
        ),
      ),
      title: Text(guest.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        'CACHED / NOT LIVE • '
        '${guest.isTemplate ? 'TEMPLATE • ' : ''}'
        '${guest.kind.toUpperCase()} • ${guest.vmid} • ${guest.node}\n'
        'Details and actions require a fresh live connection.',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: StatusChip(status: guest.status, lastObserved: true),
    ),
  );
}

class _GuestTile extends StatelessWidget {
  const _GuestTile({required this.guest, required this.controller});
  final Guest guest;
  final AppController controller;

  Future<void> _toggleFavorite(BuildContext context, String profileId) async {
    try {
      await controller.toggleGuestFavorite(guest, expectedProfileId: profileId);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update guest favorites.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Capture scope when this tile is rendered, not later when a route builds.
    final profileId = controller.active?.id;
    final stacked = MediaQuery.textScalerOf(context).scale(14) >= 21;
    final favorite = IconButton(
      tooltip: controller.isGuestFavorite(guest)
          ? 'Remove from favorites'
          : 'Add to favorites',
      onPressed: profileId == null
          ? null
          : () => _toggleFavorite(context, profileId),
      icon: Icon(
        controller.isGuestFavorite(guest)
            ? Icons.star_rounded
            : Icons.star_border_rounded,
      ),
    );
    final status = StatusChip(
      status: guest.status,
      lastObserved: !controller.isInventoryFresh,
    );
    final identity = Text(
      '${guest.isTemplate ? 'TEMPLATE • ' : ''}'
      '${guest.kind.toUpperCase()} • ${guest.vmid} • ${guest.node}'
      '${guest.pool == null ? '' : '\nPool: ${guest.pool}'}'
      '${guest.tags.isEmpty ? '' : '\nTags: ${guest.tags.join(', ')}'}',
      maxLines: stacked ? null : 3,
      overflow: stacked ? null : TextOverflow.ellipsis,
    );
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: stacked
            ? null
            : CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                foregroundColor: Theme.of(
                  context,
                ).colorScheme.onPrimaryContainer,
                child: Icon(
                  guest.kind == 'qemu'
                      ? Icons.computer_rounded
                      : Icons.view_in_ar_rounded,
                ),
              ),
        title: Text(
          guest.name,
          maxLines: stacked ? null : 1,
          overflow: stacked ? null : TextOverflow.ellipsis,
        ),
        subtitle: stacked
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  identity,
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [status, favorite],
                  ),
                ],
              )
            : identity,
        trailing: stacked
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: [favorite, status]),
        onTap: profileId == null
            ? null
            : () {
                final generation = controller.connectionGeneration;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GuestPage(
                      controller: controller,
                      guest: guest,
                      profileId: profileId,
                      generation: generation,
                    ),
                  ),
                );
              },
      ),
    );
  }
}

class _GuestsTab extends StatefulWidget {
  const _GuestsTab({required this.controller});
  final AppController controller;
  @override
  State<_GuestsTab> createState() => _GuestsTabState();
}

class _GuestsTabState extends State<_GuestsTab> {
  final search = TextEditingController();
  String query = '';
  String filter = 'all';
  GuestKindFilter kind = GuestKindFilter.all;
  GuestSort sort = GuestSort.favorites;
  String? nodeFilter;
  String? tagFilter;
  String? poolFilter;
  String? profileId;
  String? activeViewId;

  (AppController, String?, int, Inventory?, Set<String>)? _indexedSource;
  GuestListIndex? _guestIndex;

  @override
  void initState() {
    super.initState();
    profileId = widget.controller.active?.id;
  }

  @override
  void didUpdateWidget(covariant _GuestsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextId = widget.controller.active?.id;
    if (profileId != nextId) {
      // A saved list selection must not hide another profile's inventory.
      profileId = nextId;
      search.clear();
      query = '';
      filter = 'all';
      kind = GuestKindFilter.all;
      nodeFilter = null;
      tagFilter = null;
      poolFilter = null;
      sort = GuestSort.favorites;
      activeViewId = null;
    }
  }

  void _manualChange(VoidCallback update) {
    setState(() {
      activeViewId = null;
      update();
    });
  }

  void _applyView(SavedGuestView view) {
    setState(() {
      search.value = TextEditingValue(
        text: view.search,
        selection: TextSelection.collapsed(offset: view.search.length),
      );
      query = view.search;
      filter = view.status;
      kind = view.kind;
      nodeFilter = view.node;
      tagFilter = view.tag;
      poolFilter = view.pool;
      sort = view.sort;
      activeViewId = view.id;
    });
  }

  bool get _hasActiveFilters =>
      query.trim().isNotEmpty || _filterCount > 0 || activeViewId != null;

  void _clearFilters() {
    search.clear();
    setState(() {
      query = '';
      filter = 'all';
      kind = GuestKindFilter.all;
      nodeFilter = null;
      tagFilter = null;
      poolFilter = null;
      sort = GuestSort.favorites;
      activeViewId = null;
    });
  }

  int get _filterCount =>
      (filter == 'all' ? 0 : 1) +
      (kind == GuestKindFilter.all ? 0 : 1) +
      (nodeFilter == null ? 0 : 1) +
      (tagFilter == null ? 0 : 1) +
      (poolFilter == null ? 0 : 1) +
      (sort == GuestSort.favorites ? 0 : 1);

  bool _isCurrentSession(String? id, int generation) =>
      mounted &&
      widget.controller.active?.id == id &&
      widget.controller.connectionGeneration == generation;

  bool get _canCreateWorkload {
    final controller = widget.controller;
    return controller.active != null &&
        controller.isInventoryWriteSafe &&
        !controller.refreshing &&
        (controller.inventory?.nodes.any((node) => node.status == 'online') ??
            false);
  }

  Future<void> _openFilters(
    BuildContext context, {
    required List<String> nodes,
    required List<String> tags,
    required List<String> pools,
  }) async {
    final id = profileId;
    final generation = widget.controller.connectionGeneration;
    FocusScope.of(context).unfocus();
    final selection = await showModalBottomSheet<_GuestFilterSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _GuestFilterSheet(
        session: widget.controller,
        isSessionCurrent: () => _isCurrentSession(id, generation),
        status: filter,
        kind: kind,
        node: nodeFilter,
        tag: tagFilter,
        pool: poolFilter,
        sort: sort,
        nodes: nodes,
        tags: tags,
        pools: pools,
      ),
    );
    if (selection == null || !_isCurrentSession(id, generation)) return;
    if (selection.status == filter &&
        selection.kind == kind &&
        selection.node == nodeFilter &&
        selection.tag == tagFilter &&
        selection.pool == poolFilter &&
        selection.sort == sort) {
      return;
    }
    _manualChange(() {
      filter = selection.status;
      kind = selection.kind;
      nodeFilter = selection.node;
      tagFilter = selection.tag;
      poolFilter = selection.pool;
      sort = selection.sort;
    });
  }

  Future<void> _openProvisioning(BuildContext context) async {
    final controller = widget.controller;
    final id = controller.active?.id;
    if (id == null || !_canCreateWorkload) return;
    final generation = controller.connectionGeneration;
    FocusScope.of(context).unfocus();
    final choice = await showModalBottomSheet<_GuestProvisioning>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => AnimatedBuilder(
        animation: controller,
        builder: (_, _) {
          final enabled =
              _isCurrentSession(id, generation) && _canCreateWorkload;
          return _GuestControlsSheet(
            title: 'Create workload',
            children: [
              if (!enabled)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Creation needs a fresh, complete inventory and an online node on this connection.',
                  ),
                ),
              for (final option in _GuestProvisioning.values)
                ListTile(
                  key: ValueKey('guest-create-${option.name}'),
                  enabled: enabled,
                  leading: Icon(option.icon),
                  title: Text(option.label),
                  onTap: enabled
                      ? () => Navigator.pop(sheetContext, option)
                      : null,
                ),
            ],
          );
        },
      ),
    );
    if (!context.mounted ||
        choice == null ||
        !_isCurrentSession(id, generation) ||
        !_canCreateWorkload) {
      return;
    }
    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => switch (choice) {
          _GuestProvisioning.qemu => QemuCreatePage(
            controller: controller,
            profileId: id,
            generation: generation,
          ),
          _GuestProvisioning.lxc => LxcCreatePage(
            controller: controller,
            profileId: id,
            generation: generation,
          ),
        },
      ),
    );
    if (!context.mounted ||
        submitted != true ||
        !_isCurrentSession(id, generation)) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${choice.name.toUpperCase()} create task submitted. Check Tasks for its final result.',
        ),
      ),
    );
  }

  Future<void> _openSavedViews(BuildContext context) async {
    final controller = widget.controller;
    final id = profileId;
    if (id == null) return;
    final generation = controller.connectionGeneration;
    FocusScope.of(context).unfocus();
    final choice = await showModalBottomSheet<_GuestViewAction>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => AnimatedBuilder(
        animation: controller,
        builder: (_, _) {
          final current = _isCurrentSession(id, generation);
          final views = current
              ? controller.guestSavedViews
              : const <SavedGuestView>[];
          return _GuestControlsSheet(
            title: 'Saved guest views',
            children: [
              if (!current)
                const Text('The connection changed. Reopen saved views.')
              else ...[
                ListTile(
                  leading: const Icon(Icons.bookmark_add_outlined),
                  title: const Text('Save current view'),
                  onTap: () => Navigator.pop(
                    sheetContext,
                    const _GuestViewAction(_GuestViewActionKind.save),
                  ),
                ),
                if (views.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No saved views on this connection.'),
                  ),
                for (final view in views)
                  ListTile(
                    key: ValueKey('guest-saved-view-${view.id}'),
                    selected: activeViewId == view.id,
                    title: Text(view.name),
                    onTap: () => Navigator.pop(
                      sheetContext,
                      _GuestViewAction(_GuestViewActionKind.apply, view),
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove saved view ${view.name}',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => Navigator.pop(
                        sheetContext,
                        _GuestViewAction(_GuestViewActionKind.remove, view),
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
    if (!context.mounted ||
        choice == null ||
        !_isCurrentSession(id, generation)) {
      return;
    }
    switch (choice.kind) {
      case _GuestViewActionKind.save:
        await _saveCurrentView(context);
      case _GuestViewActionKind.apply:
        _applyView(choice.view!);
      case _GuestViewActionKind.remove:
        await _deleteView(context, choice.view!);
    }
  }

  Future<void> _saveCurrentView(BuildContext context) async {
    final scopedProfileId = profileId;
    if (scopedProfileId == null) return;
    final generation = widget.controller.connectionGeneration;
    var viewName = '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Save guest view'),
        scrollable: true,
        content: TextField(
          autofocus: true,
          maxLength: maxSavedGuestViewNameLength,
          decoration: const InputDecoration(
            labelText: 'View name',
            helperText: 'Saving the same name updates that view.',
          ),
          textInputAction: TextInputAction.done,
          onChanged: (value) => viewName = value,
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, viewName),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || !_isCurrentSession(scopedProfileId, generation)) {
      return;
    }
    try {
      final view = SavedGuestView.create(
        name: name,
        search: query,
        status: filter,
        kind: kind,
        node: nodeFilter,
        tag: tagFilter,
        pool: poolFilter,
        sort: sort,
      );
      final saved = await widget.controller.saveGuestView(
        view,
        expectedProfileId: scopedProfileId,
      );
      if (saved == null || !_isCurrentSession(scopedProfileId, generation)) {
        return;
      }
      setState(() => activeViewId = saved.id);
    } on FormatException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter a view name up to 40 characters.'),
          ),
        );
      }
    } on StateError {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save view. Remove an old view or use another name.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _deleteView(BuildContext context, SavedGuestView view) async {
    final scopedProfileId = profileId;
    if (scopedProfileId == null) return;
    final generation = widget.controller.connectionGeneration;
    try {
      await widget.controller.deleteGuestView(
        view.id,
        expectedProfileId: scopedProfileId,
      );
      if (_isCurrentSession(scopedProfileId, generation) &&
          activeViewId == view.id) {
        setState(() => activeViewId = null);
      }
    } on StateError {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove saved view.')),
        );
      }
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  List<OfflineInventoryGuest> _visibleOfflineGuests(
    OfflineInventorySnapshot snapshot,
  ) {
    final needle = query.trim().toLowerCase();
    final result = snapshot.guests.where((guest) {
      if (needle.isEmpty) return true;
      return guest.name.toLowerCase().contains(needle) ||
          guest.vmid.toString().contains(needle) ||
          guest.node.toLowerCase().contains(needle) ||
          guest.kind.contains(needle);
    }).toList();
    result.sort((left, right) {
      final byName = left.name.toLowerCase().compareTo(
        right.name.toLowerCase(),
      );
      if (byName != 0) return byName;
      final byVmid = left.vmid.compareTo(right.vmid);
      if (byVmid != 0) return byVmid;
      return left.node.compareTo(right.node);
    });
    return result;
  }

  Widget _buildOfflineInventory(
    BuildContext context,
    OfflineInventorySnapshot snapshot,
  ) {
    final guests = _visibleOfflineGuests(snapshot);
    return RefreshIndicator(
      onRefresh: widget.controller.refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const MessageCard(
                    key: Key('offline-inventory-banner'),
                    text:
                        'CACHED / NOT LIVE • This is a last-known inventory list. '
                        'Guest/node details, metrics, task reads and every server '
                        'action remain unavailable until a fresh live refresh succeeds.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('offline-inventory-search'),
                    controller: search,
                    onChanged: (value) => setState(() => query = value),
                    decoration: const InputDecoration(
                      hintText: 'Search cached guest, VMID, node, or type',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      Text(
                        '${guests.length} cached entries',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Snapshot ${formatAge(snapshot.fetchedAt)} • max 24h',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (guests.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: query.trim().isEmpty
                    ? 'No cached workloads'
                    : 'No cached workloads found',
                body: query.trim().isEmpty
                    ? 'The last eligible live inventory contained no cached guest entries.'
                    : 'Try another cached guest name, VMID, node, or type.',
                action: query.trim().isEmpty
                    ? null
                    : TextButton(
                        onPressed: () {
                          search.clear();
                          setState(() => query = '');
                        },
                        child: const Text('Clear search'),
                      ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              sliver: SliverList.builder(
                itemCount: guests.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _OfflineGuestTile(guest: guests[index]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inv = widget.controller.inventory;
    final controller = widget.controller;
    final cachedInventory = inv == null ? controller.cachedInventory : null;
    if (cachedInventory != null) {
      _indexedSource = null;
      _guestIndex = null;
      return _buildOfflineInventory(context, cachedInventory);
    }
    final source = (
      controller,
      controller.active?.id,
      controller.connectionGeneration,
      inv,
      controller.favoriteGuests,
    );
    if (_indexedSource != source) {
      _indexedSource = source;
      _guestIndex = GuestListIndex(
        inv?.guests ?? const [],
        isFavorite: controller.isGuestFavorite,
      );
    }
    final index = _guestIndex!;
    final selectedView = controller.guestSavedViews
        .where((view) => view.id == activeViewId)
        .firstOrNull;
    final canCreate = _canCreateWorkload;
    final guests = index.visible(
      search: query,
      status: filter,
      kind: kind,
      node: nodeFilter,
      tag: tagFilter,
      pool: poolFilter,
      sort: sort,
    );
    return RefreshIndicator(
      onRefresh: widget.controller.refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
                  child: TextField(
                    key: const Key('guest-search'),
                    controller: search,
                    onChanged: (value) => _manualChange(() => query = value),
                    decoration: InputDecoration(
                      labelText: 'Search guests',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear guest search',
                              onPressed: () {
                                search.clear();
                                _manualChange(() => query = '');
                              },
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            key: const Key('guest-filter-button'),
                            onPressed: () => _openFilters(
                              context,
                              nodes: index.nodes,
                              tags: index.tags,
                              pools: index.pools,
                            ),
                            icon: const Icon(Icons.tune_rounded),
                            label: Text(
                              _filterCount == 0
                                  ? 'Filters'
                                  : 'Filters ($_filterCount)',
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('guest-views-button'),
                        tooltip: 'Saved guest views',
                        icon: Icon(
                          selectedView == null
                              ? Icons.bookmark_border_rounded
                              : Icons.bookmark_rounded,
                        ),
                        onPressed: profileId == null
                            ? null
                            : () => _openSavedViews(context),
                      ),
                      IconButton.filledTonal(
                        key: const Key('guest-provision-button'),
                        tooltip: canCreate
                            ? 'Create workload'
                            : 'Create workload unavailable: a fresh, complete inventory and an online node are required',
                        onPressed: canCreate
                            ? () => _openProvisioning(context)
                            : null,
                        icon: const Icon(Icons.add_rounded),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      Text(
                        filter == 'templates'
                            ? '${guests.length} templates'
                            : '${guests.length} workloads',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        inv == null
                            ? 'No live data'
                            : widget.controller.isInventoryFresh
                            ? 'Live'
                            : 'Last observed',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (filter != 'all') Text(_guestStatusLabels[filter]!),
                      if (selectedView != null)
                        Text('View: ${selectedView.name}'),
                      if (_hasActiveFilters)
                        TextButton(
                          key: const Key('guest-clear-filters'),
                          onPressed: _clearFilters,
                          child: const Text('Clear filters'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
          if (inv == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Not connected',
                body: 'Refresh or verify the connection to browse workloads.',
                action: FilledButton.tonalIcon(
                  onPressed: widget.controller.refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Refresh'),
                ),
              ),
            )
          else if (guests.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: 'No workloads found',
                body:
                    'Try a different search or filter, or check token permissions.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _GuestTile(
                      guest: guests[index],
                      controller: widget.controller,
                    ),
                  ),
                  childCount: guests.length,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

void _openTaskDetails(
  BuildContext context,
  AppController controller, {
  required String node,
  required String upid,
  required String title,
}) {
  final profileId = controller.active?.id;
  if (profileId == null) return;
  final generation = controller.connectionGeneration;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => TaskDetailsPage(
        controller: controller,
        profileId: profileId,
        generation: generation,
        node: node,
        upid: upid,
        title: title,
      ),
    ),
  );
}

class _TasksTab extends StatefulWidget {
  const _TasksTab({super.key, required this.controller});
  final AppController controller;

  @override
  State<_TasksTab> createState() => _TasksTabState();
}

class _TasksTabState extends State<_TasksTab> {
  final search = TextEditingController();
  String query = '';
  String nodeFilter = '';
  TaskActorFilter actorFilter = anyTaskActor;
  List<RecentServerTask>? _indexedSource;
  TaskHistoryIndex? _taskHistory;
  ServerTaskStateFilter stateFilter = ServerTaskStateFilter.all;

  bool get _hasActiveFilters =>
      query.trim().isNotEmpty ||
      nodeFilter.isNotEmpty ||
      actorFilter.applied ||
      stateFilter != ServerTaskStateFilter.all;

  void _clearFilters() {
    search.clear();
    setState(() {
      query = '';
      nodeFilter = '';
      actorFilter = anyTaskActor;
      stateFilter = ServerTaskStateFilter.all;
    });
  }

  Future<void> _openActorFilter(TaskHistoryIndex index) async {
    final controller = widget.controller;
    final profile = controller.active?.id;
    final generation = controller.connectionGeneration;
    bool current() =>
        mounted &&
        identical(widget.controller, controller) &&
        controller.active?.id == profile &&
        controller.connectionGeneration == generation;
    const unknown = 'Unknown actor'; // Never a valid server actor ID.
    final choices = [
      ...index.actors,
      if (index.hasUnknownActor || actorFilter == unknownTaskActor) unknown,
      if (actorFilter.actor case final actor?)
        if (!index.actors.contains(actor)) actor,
    ];
    FocusScope.of(context).unfocus();
    final result = await Navigator.of(context).push<({String? value})>(
      MaterialPageRoute(
        builder: (_) => AnimatedBuilder(
          animation: controller,
          builder: (context, _) => current()
              ? _FilterChoicePage(
                  title: 'Actor',
                  allLabel: 'All actors',
                  choices: choices,
                  selected: actorFilter.applied
                      ? actorFilter.actor ?? unknown
                      : null,
                  searchKey: const Key('task-actor-search'),
                )
              : const _ChangedFilterConnectionPage(),
        ),
      ),
    );
    if (result == null || !current()) return;
    final value = result.value;
    setState(() {
      actorFilter = value == null
          ? anyTaskActor
          : value == unknown
          ? unknownTaskActor
          : (applied: true, actor: value);
    });
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final sessionTasks = controller.tasks;
    final serverTasks = controller.serverTasks;
    if (!identical(_indexedSource, serverTasks)) {
      _indexedSource = serverTasks;
      _taskHistory = TaskHistoryIndex(serverTasks);
    }
    final index = _taskHistory!;
    final nodes = index.nodes;
    final missingNode = nodeFilter.isNotEmpty && !nodes.contains(nodeFilter);
    final missingActor =
        actorFilter.applied &&
        (actorFilter.actor == null
            ? !index.hasUnknownActor
            : !index.actors.contains(actorFilter.actor));
    final visible = index.visible(
      search: query,
      node: nodeFilter,
      status: stateFilter,
      actor: actorFilter,
    );
    final empty =
        sessionTasks.isEmpty &&
        serverTasks.isEmpty &&
        controller.serverTaskMessage == null &&
        !_hasActiveFilters;
    return RefreshIndicator(
      onRefresh: controller.refresh,
      child: CustomScrollView(
        key: const Key('task-history-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (empty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'No recent tasks visible',
                body:
                    'Pull to refresh. Task visibility depends on Proxmox permissions.',
                action: FilledButton.tonalIcon(
                  onPressed: controller.refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Refresh'),
                ),
              ),
            )
          else ...[
            if (serverTasks.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
                sliver: SliverToBoxAdapter(
                  child: _TaskSummaryBar(
                    running: index.count(ServerTaskStateFilter.running),
                    succeeded: index.count(ServerTaskStateFilter.succeeded),
                    failed: index.count(ServerTaskStateFilter.failed),
                    unknown: index.count(ServerTaskStateFilter.unknown),
                  ),
                ),
              ),
            if (sessionTasks.isNotEmpty) ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 0),
                sliver: SliverToBoxAdapter(
                  child: SectionHeading(
                    title: 'This session',
                    trailing: '${sessionTasks.length} TRACKED',
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                sliver: SliverList.builder(
                  itemCount: sessionTasks.length,
                  itemBuilder: (context, index) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _SessionTaskCard(
                      task: sessionTasks[index],
                      controller: controller,
                    ),
                  ),
                ),
              ),
            ],
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                18,
                sessionTasks.isEmpty ? 18 : 22,
                18,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeading(
                      title: 'Recent server tasks',
                      trailing: serverTasks.isEmpty
                          ? ''
                          : '${visible.length} OF ${serverTasks.length} VISIBLE',
                    ),
                    const SizedBox(height: 10),
                    if (controller.serverTaskMessage != null) ...[
                      MessageCard(text: controller.serverTaskMessage!),
                      const SizedBox(height: 10),
                    ],
                    if (serverTasks.isNotEmpty || _hasActiveFilters) ...[
                      TextField(
                        key: const Key('task-history-search'),
                        controller: search,
                        onChanged: (value) => setState(() => query = value),
                        decoration: InputDecoration(
                          labelText: 'Search recent tasks',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear task search',
                                  onPressed: () {
                                    search.clear();
                                    setState(() => query = '');
                                  },
                                  icon: const Icon(Icons.close_rounded),
                                ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final largeText =
                              MediaQuery.textScalerOf(context).scale(14) >= 21;
                          final fullWidth = constraints.maxWidth;
                          final width = largeText || fullWidth < 330
                              ? fullWidth
                              : (fullWidth - 12) / 2;
                          return Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              SizedBox(
                                width: width,
                                child: Semantics(
                                  label: 'Filter recent tasks by node',
                                  child: DropdownButton<String>(
                                    key: const Key('task-node-filter'),
                                    isExpanded: true,
                                    itemHeight: null,
                                    value: nodeFilter,
                                    items: [
                                      const DropdownMenuItem(
                                        value: '',
                                        child: Text('All nodes'),
                                      ),
                                      if (missingNode)
                                        DropdownMenuItem(
                                          value: nodeFilter,
                                          child: Text(
                                            '$nodeFilter (not visible)',
                                          ),
                                        ),
                                      for (final node in nodes)
                                        DropdownMenuItem(
                                          value: node,
                                          child: Text(node),
                                        ),
                                    ],
                                    onChanged: (value) => setState(
                                      () => nodeFilter = value ?? '',
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: width,
                                child: Semantics(
                                  label: 'Filter recent tasks by state',
                                  child: DropdownButton<ServerTaskStateFilter>(
                                    key: const Key('task-state-filter'),
                                    isExpanded: true,
                                    itemHeight: null,
                                    value: stateFilter,
                                    items: const [
                                      DropdownMenuItem(
                                        value: ServerTaskStateFilter.all,
                                        child: Text('All states'),
                                      ),
                                      DropdownMenuItem(
                                        value: ServerTaskStateFilter.running,
                                        child: Text('Running'),
                                      ),
                                      DropdownMenuItem(
                                        value: ServerTaskStateFilter.succeeded,
                                        child: Text('Succeeded'),
                                      ),
                                      DropdownMenuItem(
                                        value: ServerTaskStateFilter.failed,
                                        child: Text('Failed'),
                                      ),
                                      DropdownMenuItem(
                                        value: ServerTaskStateFilter.unknown,
                                        child: Text('Unknown'),
                                      ),
                                    ],
                                    onChanged: (value) => setState(
                                      () => stateFilter =
                                          value ?? ServerTaskStateFilter.all,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      if (index.actors.isNotEmpty || actorFilter.applied)
                        ListTile(
                          key: const Key('task-actor-filter'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Actor'),
                          subtitle: Text(
                            !actorFilter.applied
                                ? 'All actors'
                                : '${actorFilter.actor ?? 'Unknown actor'}'
                                      '${missingActor ? ' (not visible)' : ''}',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _openActorFilter(index),
                        ),
                      if (_hasActiveFilters)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            key: const Key('task-clear-filters'),
                            onPressed: _clearFilters,
                            child: const Text('Clear filters'),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
              ),
            ),
            if (serverTasks.isEmpty && controller.serverTaskMessage == null)
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(18, 12, 18, 30),
                sliver: SliverToBoxAdapter(
                  child: MessageCard(
                    text: 'No recent server tasks are visible to this token.',
                  ),
                ),
              )
            else if (serverTasks.isNotEmpty && visible.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
                sliver: SliverToBoxAdapter(
                  child: MessageCard(
                    text: missingNode || missingActor
                        ? 'No recent tasks match. The selected node or actor is not visible in this snapshot.'
                        : 'No recent tasks match these filters. Clear filters or choose another state, node, or actor.',
                  ),
                ),
              )
            else if (visible.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
                sliver: SliverList.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _ServerTaskCard(
                      task: visible[index],
                      controller: controller,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _TaskSummaryBar extends StatelessWidget {
  const _TaskSummaryBar({
    required this.running,
    required this.succeeded,
    required this.failed,
    required this.unknown,
  });

  final int running;
  final int succeeded;
  final int failed;
  final int unknown;

  @override
  Widget build(BuildContext context) {
    final status =
        Theme.of(context).extension<VirtHelmStatusColors>() ??
        const VirtHelmStatusColors(
          positive: Color(0xFF087A64),
          warning: Color(0xFF9A5A12),
          error: Color(0xFFB3261E),
          neutral: Color(0xFF5F6368),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _TaskCount(
              label: 'Running',
              count: running,
              color: Theme.of(context).colorScheme.primary,
            ),
            _TaskCount(
              label: 'Succeeded',
              count: succeeded,
              color: status.positive,
            ),
            _TaskCount(label: 'Failed', count: failed, color: status.error),
            _TaskCount(label: 'Unknown', count: unknown, color: status.neutral),
          ],
        ),
      ),
    );
  }
}

class _TaskCount extends StatelessWidget {
  const _TaskCount({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.09),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: 0.18)),
    ),
    child: Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '$count',
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _SessionTaskCard extends StatelessWidget {
  const _SessionTaskCard({required this.task, required this.controller});
  final TrackedTask task;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final finished = task.outcome != OperationOutcome.running;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  finished
                      ? Icons.task_alt_rounded
                      : Icons.pending_actions_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    task.title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            StatusChip(status: task.outcome.name),
            const SizedBox(height: 10),
            Text(
              '${task.node} • ${formatAge(task.startedAt)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (task.detail != null) ...[
              const SizedBox(height: 6),
              Text(task.detail!, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => _openTaskDetails(
                context,
                controller,
                node: task.node,
                upid: task.upid,
                title: task.title,
              ),
              icon: const Icon(Icons.list_alt_outlined),
              label: const Text('View details'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerTaskCard extends StatelessWidget {
  const _ServerTaskCard({required this.task, required this.controller});
  final RecentServerTask task;
  final AppController controller;

  IconData get _stateIcon => switch (task.stateLabel) {
    'running' => Icons.sync_rounded,
    'succeeded' => Icons.task_alt_rounded,
    'failed' => Icons.error_outline_rounded,
    _ => Icons.help_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final started = task.startedAt;
    final resource = task.resourceId == null || task.resourceId!.isEmpty
        ? ''
        : ' • ${task.resourceId!}';
    final scheme = Theme.of(context).colorScheme;
    void openDetails() => _openTaskDetails(
      context,
      controller,
      node: task.node,
      upid: task.upid,
      title: task.operationLabel,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: openDetails,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          child: Row(
            children: [
              Icon(_stateIcon, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${task.operationLabel}$resource',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    StatusChip(status: task.stateLabel),
                    const SizedBox(height: 6),
                    Text(
                      '${task.node} • '
                      '${started == null ? 'time unavailable' : formatAge(started)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (task.exitStatus != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Exit: ${task.exitStatus!}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsTab extends StatelessWidget {
  const _SettingsTab({required this.controller});
  final AppController controller;

  Future<void> _updateTheme(
    BuildContext context,
    AppThemePreference value,
  ) async {
    try {
      await controller.setThemePreference(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateRefresh(
    BuildContext context,
    AutoRefreshPreference value,
  ) async {
    try {
      await controller.setAutoRefreshPreference(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateNodeMetrics(BuildContext context, bool value) async {
    try {
      await controller.setShowNodeMetrics(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateHighContrast(BuildContext context, bool value) async {
    try {
      await controller.setHighContrast(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateReduceMotion(BuildContext context, bool value) async {
    try {
      await controller.setReduceMotion(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateOfflineOverview(BuildContext context, bool value) async {
    try {
      await controller.setOfflineOverviewEnabled(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateOfflineInventory(BuildContext context, bool value) async {
    try {
      await controller.setOfflineInventoryEnabled(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateForegroundNotificationPolicy(
    BuildContext context,
    ForegroundNotificationPolicy policy,
  ) async {
    final profileId = controller.active?.id;
    if (profileId == null) return;
    try {
      final accepted = await controller.setForegroundNotificationPolicy(
        policy,
        expectedProfileId: profileId,
      );
      if (!accepted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Notifications remain off. Android notification permission was not granted.',
            ),
          ),
        );
      }
    } on FormatException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Quiet-hour start and end times must be different.'),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateNotificationLockScreenPrivacy(
    BuildContext context,
    IncidentNotificationLockScreenPrivacy value,
  ) async {
    try {
      final applied = await controller.setNotificationLockScreenPrivacy(value);
      if (!applied && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not apply the Android lock-screen privacy setting.',
            ),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateIncidentMaintenance(
    BuildContext context,
    Duration? duration,
  ) async {
    final profileId = controller.active?.id;
    if (profileId == null) return;
    final until = duration == null
        ? null
        : DateTime.now().toUtc().add(duration);
    try {
      final applied = await controller.setIncidentNotificationMaintenanceUntil(
        until,
        expectedProfileId: profileId,
      );
      if (!applied && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not apply maintenance notification silence.'),
          ),
        );
      }
    } on FormatException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Maintenance silence must end within 24 hours.'),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _pickQuietTime(
    BuildContext context, {
    required bool start,
  }) async {
    final policy = controller.foregroundNotificationPolicy;
    final minute = start ? policy.quietStartMinute : policy.quietEndMinute;
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      helpText: start ? 'Quiet hours start' : 'Quiet hours end',
    );
    if (selected == null || !context.mounted) return;
    final nextMinute = selected.hour * 60 + selected.minute;
    final next = start
        ? policy.copyWith(quietStartMinute: nextMinute)
        : policy.copyWith(quietEndMinute: nextMinute);
    await _updateForegroundNotificationPolicy(context, next);
  }

  List<int> _cooldownOptions(int current) {
    final values = <int>{0, 15, 30, 60, 120, 240, current}.toList()..sort();
    return values;
  }

  String _cooldownLabel(int minutes) {
    if (minutes == 0) return 'No cooldown';
    if (minutes < 60) return '$minutes minutes';
    if (minutes == 60) return '1 hour';
    if (minutes % 60 == 0) return '${minutes ~/ 60} hours';
    return '$minutes minutes';
  }

  String _formatMinute(BuildContext context, int minute) =>
      MaterialLocalizations.of(
        context,
      ).formatTimeOfDay(TimeOfDay(hour: minute ~/ 60, minute: minute % 60));

  String _formatMaintenanceUntil(BuildContext context, DateTime value) {
    final local = value.toLocal();
    final material = MaterialLocalizations.of(context);
    return '${material.formatMediumDate(local)} '
        '${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  void _showPreferenceError(BuildContext context) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save local setting.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    key: const Key('settings-list'),
    padding: const EdgeInsets.all(18),
    children: [
      const _SettingsHeading('Connection', Icons.dns_outlined),
      const SizedBox(height: 10),
      Card(
        child: ListTile(
          key: const Key('manage-connections'),
          leading: const Icon(Icons.dns_outlined),
          title: const Text('Manage connections'),
          subtitle: Text(
            controller.profiles.isEmpty
                ? 'Add a Proxmox VE server.'
                : '${controller.profiles.length} saved',
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ConnectionsPage(controller: controller),
            ),
          ),
        ),
      ),
      const SizedBox(height: 18),
      const _SettingsHeading(
        'Appearance & accessibility',
        Icons.palette_outlined,
      ),
      const SizedBox(height: 10),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Appearance'),
              DropdownButton<AppThemePreference>(
                key: const Key('theme-preference'),
                value: controller.themePreference,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(
                    value: AppThemePreference.system,
                    child: Text('Device theme'),
                  ),
                  DropdownMenuItem(
                    value: AppThemePreference.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: AppThemePreference.dark,
                    child: Text('Dark'),
                  ),
                  DropdownMenuItem(
                    value: AppThemePreference.amoled,
                    child: Text('AMOLED black'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    unawaited(_updateTheme(context, value));
                  }
                },
              ),
              const Divider(),
              SwitchListTile(
                key: const Key('high-contrast-preference'),
                contentPadding: EdgeInsets.zero,
                title: const Text('High contrast'),
                subtitle: const Text(
                  'Stronger borders and status contrast. Respects Android settings.',
                ),
                value: controller.highContrast,
                onChanged: (value) =>
                    unawaited(_updateHighContrast(context, value)),
              ),
              const Divider(),
              SwitchListTile(
                key: const Key('reduce-motion-preference'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Reduce motion'),
                subtitle: const Text(
                  'Fewer animations. Respects Android settings.',
                ),
                value: controller.reduceMotion,
                onChanged: (value) =>
                    unawaited(_updateReduceMotion(context, value)),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      const _SettingsHeading('Refresh & Home', Icons.refresh_rounded),
      const SizedBox(height: 8),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Automatic read refresh'),
              DropdownButton<AutoRefreshPreference>(
                key: const Key('refresh-preference'),
                value: controller.autoRefreshPreference,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(
                    value: AutoRefreshPreference.off,
                    child: Text('Manual only'),
                  ),
                  DropdownMenuItem(
                    value: AutoRefreshPreference.every30Seconds,
                    child: Text('Every 30 seconds'),
                  ),
                  DropdownMenuItem(
                    value: AutoRefreshPreference.every60Seconds,
                    child: Text('Every minute'),
                  ),
                  DropdownMenuItem(
                    value: AutoRefreshPreference.every120Seconds,
                    child: Text('Every 2 minutes'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    unawaited(_updateRefresh(context, value));
                  }
                },
              ),
              const Text(
                'Reads only while the app is open. Pauses on inventory or sign-in errors.',
              ),
              const Divider(),
              SwitchListTile(
                key: const Key('node-metrics-preference'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Show node metrics'),
                subtitle: const Text('CPU, memory and uptime on Home.'),
                value: controller.showNodeMetrics,
                onChanged: (value) =>
                    unawaited(_updateNodeMetrics(context, value)),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      const _SettingsHeading('Offline data', Icons.save_outlined),
      const SizedBox(height: 8),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                key: const Key('offline-overview-preference'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep offline overview counts'),
                subtitle: const Text(
                  'Optional per-connection storage of timestamped node and '
                  'guest counts only. No names, VMIDs or task logs. '
                  'Turn off to erase this connection’s cached counts.',
                ),
                value: controller.offlineOverviewEnabled,
                onChanged: (value) =>
                    unawaited(_updateOfflineOverview(context, value)),
              ),
              const Divider(),
              SwitchListTile(
                key: const Key('offline-inventory-preference'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep offline inventory list'),
                subtitle: const Text(
                  'Separate opt-in: stores node names plus guest name, VMID, '
                  'type, node and last-known status for up to 24 hours. '
                  'No metrics, tags, pools, storage/config/task data or credentials. '
                  'Cached entries are display-only; turn off to erase them.',
                ),
                value: controller.offlineInventoryEnabled,
                onChanged: (value) =>
                    unawaited(_updateOfflineInventory(context, value)),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      const _SettingsHeading(
        'Monitoring & notifications',
        Icons.notifications_outlined,
      ),
      const SizedBox(height: 10),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Lock-screen privacy'),
              DropdownButton<IncidentNotificationLockScreenPrivacy>(
                key: const Key('incident-notification-lock-screen-privacy'),
                value: controller.notificationLockScreenPrivacy,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(
                    value: IncidentNotificationLockScreenPrivacy.hidden,
                    child: Text('Hide on secure lock screen'),
                  ),
                  DropdownMenuItem(
                    value: IncidentNotificationLockScreenPrivacy.generic,
                    child: Text('Show generic VirtHelm alert'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    unawaited(
                      _updateNotificationLockScreenPrivacy(context, value),
                    );
                  }
                },
              ),
              Text(
                controller.notificationLockScreenPrivacy ==
                        IncidentNotificationLockScreenPrivacy.hidden
                    ? 'Default: Android is asked to reveal no part of VirtHelm incident notifications on a secure lock screen.'
                    : 'Only the generic VirtHelm incident title/icon may appear; infrastructure names, VMIDs, task IDs and logs remain excluded.',
              ),
              const Text(
                'This device setting applies to both foreground and scheduled incident notifications. Android system/channel settings can further restrict lock-screen visibility.',
              ),
              const Divider(),
              Text(
                'Maintenance notification silence',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Text(
                controller.incidentNotificationMaintenanceActive
                    ? 'Active until ${_formatMaintenanceUntil(context, controller.incidentNotificationMaintenanceUntil!)}.'
                    : 'Off. Start a bounded local silence window when planned work would otherwise create expected alerts.',
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    key: const Key('incident-maintenance-1h'),
                    onPressed: () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 1),
                      ),
                    ),
                    child: const Text('1 hour'),
                  ),
                  OutlinedButton(
                    key: const Key('incident-maintenance-4h'),
                    onPressed: () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 4),
                      ),
                    ),
                    child: const Text('4 hours'),
                  ),
                  OutlinedButton(
                    key: const Key('incident-maintenance-12h'),
                    onPressed: () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 12),
                      ),
                    ),
                    child: const Text('12 hours'),
                  ),
                  OutlinedButton(
                    key: const Key('incident-maintenance-24h'),
                    onPressed: () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 24),
                      ),
                    ),
                    child: const Text('24 hours'),
                  ),
                  if (controller.incidentNotificationMaintenanceActive)
                    TextButton(
                      key: const Key('incident-maintenance-end'),
                      onPressed: () =>
                          unawaited(_updateIncidentMaintenance(context, null)),
                      child: const Text('End now'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Starts immediately and suppresses only Android incident delivery for this connection, in both foreground and scheduled modes. Incidents, health, history and scheduled reads continue normally; suppressed occurrences are not queued for later.',
              ),
              const Divider(),
              SwitchListTile(
                key: const Key('foreground-incident-notifications'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Foreground incident notifications'),
                subtitle: const Text(
                  'Opt in to a generic Android notification when a new '
                  'incident occurrence is observed while VirtHelm is open.',
                ),
                value: controller.foregroundNotificationPolicy.enabled,
                onChanged: (value) => unawaited(
                  _updateForegroundNotificationPolicy(
                    context,
                    controller.foregroundNotificationPolicy.copyWith(
                      enabled: value,
                    ),
                  ),
                ),
              ),
              if (controller.foregroundNotificationPolicy.enabled) ...[
                const Divider(),
                SwitchListTile(
                  key: const Key('incident-notification-quiet-hours'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Quiet hours'),
                  subtitle: const Text(
                    'Suppress Android delivery only. Incidents remain visible '
                    'and continue to count toward current health.',
                  ),
                  value:
                      controller.foregroundNotificationPolicy.quietHoursEnabled,
                  onChanged: (value) => unawaited(
                    _updateForegroundNotificationPolicy(
                      context,
                      controller.foregroundNotificationPolicy.copyWith(
                        quietHoursEnabled: value,
                      ),
                    ),
                  ),
                ),
                if (controller
                    .foregroundNotificationPolicy
                    .quietHoursEnabled) ...[
                  ListTile(
                    key: const Key('incident-notification-quiet-start'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Starts'),
                    trailing: Text(
                      _formatMinute(
                        context,
                        controller
                            .foregroundNotificationPolicy
                            .quietStartMinute,
                      ),
                    ),
                    onTap: () =>
                        unawaited(_pickQuietTime(context, start: true)),
                  ),
                  ListTile(
                    key: const Key('incident-notification-quiet-end'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Ends'),
                    trailing: Text(
                      _formatMinute(
                        context,
                        controller.foregroundNotificationPolicy.quietEndMinute,
                      ),
                    ),
                    onTap: () =>
                        unawaited(_pickQuietTime(context, start: false)),
                  ),
                ],
                const Divider(),
                const Text('Notification cooldown'),
                DropdownButton<int>(
                  key: const Key('incident-notification-cooldown'),
                  value:
                      controller.foregroundNotificationPolicy.cooldownMinutes,
                  isExpanded: true,
                  items:
                      _cooldownOptions(
                            controller
                                .foregroundNotificationPolicy
                                .cooldownMinutes,
                          )
                          .map(
                            (minutes) => DropdownMenuItem<int>(
                              value: minutes,
                              child: Text(_cooldownLabel(minutes)),
                            ),
                          )
                          .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      unawaited(
                        _updateForegroundNotificationPolicy(
                          context,
                          controller.foregroundNotificationPolicy.copyWith(
                            cooldownMinutes: value,
                          ),
                        ),
                      );
                    }
                  },
                ),
                const Text(
                  'Quiet hours use this device’s local time. The foreground '
                  'cooldown is checked against the last successful foreground '
                  'or scheduled notification for this connection. Suppressed '
                  'notifications are not queued for later delivery.',
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'Notification text is generic and excludes profile names, '
                'infrastructure names, VMIDs, task IDs and task logs. '
                'Tapping an incident notification opens the Incidents tab; '
                'when exactly one current incident matches, that card is focused '
                'using only an opaque profile-scoped digest. The Android intent '
                'carries no raw profile or resource selector. '
                'Scheduled monitoring, when enabled for a connection, uses the same lock-screen privacy setting.',
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      const _SettingsHeading('Security & privacy', Icons.shield_outlined),
      const SizedBox(height: 10),
      const Card(
        child: Padding(
          padding: EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Protected by design',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 8),
              Text(
                'HTTPS certificate verification by default (per-connection insecure opt-in available) • encrypted token storage • no automatic write retries • no analytics backend',
              ),
              SizedBox(height: 12),
              Text(
                'Preview build: no console, unattended guest actions, critical-paging guarantee, or automatic write retries. Scheduled checks are best-effort and inexact. Use VPN for remote access.',
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      const _SettingsHeading('About', Icons.info_outline_rounded),
      const SizedBox(height: 10),
      Card(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: Text('$virthelmDisplayName $virthelmDisplayVersion'),
              subtitle: const Text(
                'Independent, unofficial Proxmox VE client. '
                'Preview build for Android phones.',
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Open-source licenses'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showLicensePage(
                context: context,
                applicationName: virthelmDisplayName,
                applicationVersion: virthelmDisplayVersion,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _SettingsHeading extends StatelessWidget {
  const _SettingsHeading(this.label, this.icon);

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 20, color: theme.colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(label, style: theme.textTheme.titleMedium),
          ),
        ),
      ],
    );
  }
}

const _guestStatusLabels = {
  'all': 'All',
  'favorites': 'Favorites',
  'running': 'Running',
  'stopped': 'Stopped',
  'templates': 'Templates',
};

enum _GuestProvisioning {
  qemu('Create VM', Icons.add_box_outlined),
  lxc('Create container', Icons.inventory_2_outlined);

  const _GuestProvisioning(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _GuestViewActionKind { save, apply, remove }

class _GuestViewAction {
  const _GuestViewAction(this.kind, [this.view]);
  final _GuestViewActionKind kind;
  final SavedGuestView? view;
}

class _GuestControlsSheet extends StatelessWidget {
  const _GuestControlsSheet({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );
}

class _GuestFilterSelection {
  const _GuestFilterSelection({
    required this.status,
    required this.kind,
    required this.node,
    required this.tag,
    required this.pool,
    required this.sort,
  });

  final String status;
  final GuestKindFilter kind;
  final String? node;
  final String? tag;
  final String? pool;
  final GuestSort sort;
}

class _GuestFilterSheet extends StatefulWidget {
  const _GuestFilterSheet({
    required this.session,
    required this.isSessionCurrent,
    required this.status,
    required this.kind,
    required this.node,
    required this.tag,
    required this.pool,
    required this.sort,
    required this.nodes,
    required this.tags,
    required this.pools,
  });

  final Listenable session;
  final bool Function() isSessionCurrent;
  final String status;
  final GuestKindFilter kind;
  final String? node;
  final String? tag;
  final String? pool;
  final GuestSort sort;
  final List<String> nodes;
  final List<String> tags;
  final List<String> pools;

  @override
  State<_GuestFilterSheet> createState() => _GuestFilterSheetState();
}

class _GuestFilterSheetState extends State<_GuestFilterSheet> {
  late String status;
  late GuestKindFilter kind;
  String? node;
  String? tag;
  String? pool;
  late GuestSort sort;

  @override
  void initState() {
    super.initState();
    status = widget.status;
    kind = widget.kind;
    node = widget.node;
    tag = widget.tag;
    pool = widget.pool;
    sort = widget.sort;
  }

  void _reset() {
    setState(() {
      status = 'all';
      kind = GuestKindFilter.all;
      node = null;
      tag = null;
      pool = null;
      sort = GuestSort.favorites;
    });
  }

  Widget _options<T>(
    BuildContext context,
    String title, {
    required T selected,
    required Iterable<(T, String, String?)> choices,
    required ValueChanged<T> onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.labelLarge),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (value, label, key) in choices)
              ChoiceChip(
                key: key == null ? null : ValueKey(key),
                label: Text(label),
                selected: selected == value,
                onSelected: (_) => setState(() => onChanged(value)),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _dimension(
    BuildContext context, {
    required String title,
    required String keyName,
    required String allLabel,
    required String? selected,
    required List<String> available,
    required ValueChanged<String?> onChanged,
  }) {
    const inlineLimit = 12;
    final choices = selected != null && !available.contains(selected)
        ? [...available, selected]
        : available;
    if (choices.length <= inlineLimit) {
      return _options<String?>(
        context,
        title,
        selected: selected,
        choices: [
          (null, allLabel, 'guest-filter-all-$keyName'),
          for (final value in choices)
            (value, value, 'guest-filter-$keyName-$value'),
        ],
        onChanged: onChanged,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        key: ValueKey('guest-filter-picker-$keyName'),
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(selected ?? allLabel),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          final result = await Navigator.of(context).push<({String? value})>(
            MaterialPageRoute(
              builder: (_) => AnimatedBuilder(
                animation: widget.session,
                builder: (context, _) => widget.isSessionCurrent()
                    ? _FilterChoicePage(
                        title: title,
                        allLabel: allLabel,
                        choices: choices,
                        selected: selected,
                      )
                    : const _ChangedFilterConnectionPage(),
              ),
            ),
          );
          if (!mounted || result == null || !widget.isSessionCurrent()) return;
          setState(() => onChanged(result.value));
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.session,
    builder: (context, _) => widget.isSessionCurrent()
        ? _activeFilters(context)
        : SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Connection changed. Reopen filters to continue.'),
                  TextButton(
                    key: const Key('guest-filter-cancel'),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ),
  );

  Widget _activeFilters(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            'Filter guests',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                      ),
                      TextButton(onPressed: _reset, child: const Text('Reset')),
                    ],
                  ),
                  _options(
                    context,
                    'Status',
                    selected: status,
                    choices: [
                      for (final option in _guestStatusLabels.entries)
                        (
                          option.key,
                          option.value,
                          'guest-filter-status-${option.key}',
                        ),
                    ],
                    onChanged: (value) => status = value,
                  ),
                  _options(
                    context,
                    'Type',
                    selected: kind,
                    choices: const [
                      (GuestKindFilter.all, 'Any type', null),
                      (GuestKindFilter.qemu, 'VMs', null),
                      (GuestKindFilter.lxc, 'Containers', null),
                    ],
                    onChanged: (value) => kind = value,
                  ),
                  _dimension(
                    context,
                    title: 'Node',
                    keyName: 'node',
                    allLabel: 'All nodes',
                    selected: node,
                    available: widget.nodes,
                    onChanged: (value) => node = value,
                  ),
                  _dimension(
                    context,
                    title: 'Tag',
                    keyName: 'tag',
                    allLabel: 'All tags',
                    selected: tag,
                    available: widget.tags,
                    onChanged: (value) => tag = value,
                  ),
                  _dimension(
                    context,
                    title: 'Pool',
                    keyName: 'pool',
                    allLabel: 'All pools',
                    selected: pool,
                    available: widget.pools,
                    onChanged: (value) => pool = value,
                  ),
                  _options(
                    context,
                    'Sort',
                    selected: sort,
                    choices: [
                      for (final value in GuestSort.values)
                        (value, value.label, 'guest-filter-sort-${value.name}'),
                    ],
                    onChanged: (value) => sort = value,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(
                key: const Key('guest-filter-cancel'),
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  key: const Key('guest-filter-apply'),
                  onPressed: () => Navigator.pop(
                    context,
                    _GuestFilterSelection(
                      status: status,
                      kind: kind,
                      node: node,
                      tag: tag,
                      pool: pool,
                      sort: sort,
                    ),
                  ),
                  child: const Text('Apply filters'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _FilterChoicePage extends StatefulWidget {
  const _FilterChoicePage({
    required this.title,
    required this.allLabel,
    required this.choices,
    required this.selected,
    this.searchKey = const Key('guest-dimension-search'),
  });

  final String title;
  final String allLabel;
  final List<String> choices;
  final String? selected;
  final Key searchKey;

  @override
  State<_FilterChoicePage> createState() => _FilterChoicePageState();
}

class _FilterChoicePageState extends State<_FilterChoicePage> {
  final _scroll = ScrollController();
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _select(String? value) => Navigator.of(context).pop((value: value));

  @override
  Widget build(BuildContext context) {
    final choices = _query.isEmpty
        ? widget.choices
        : widget.choices
              .where((value) => value.toLowerCase().contains(_query))
              .toList();
    return Scaffold(
      appBar: AppBar(title: Text('Choose ${widget.title.toLowerCase()}')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
              child: TextField(
                key: widget.searchKey,
                decoration: InputDecoration(
                  labelText: 'Search ${widget.title.toLowerCase()} choices',
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
                onChanged: (value) {
                  final query = value.trim().toLowerCase();
                  if (query == _query) return;
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                  setState(() => _query = query);
                },
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                itemCount: choices.isEmpty ? 2 : choices.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return _choice(widget.allLabel, null);
                  }
                  if (choices.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No matching choices'),
                    );
                  }
                  final value = choices[index - 1];
                  return _choice(value, value);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _choice(String label, String? value) {
    final selected = value == widget.selected;
    return ListTile(
      title: Text(label),
      selected: selected,
      trailing: selected ? const Icon(Icons.check_rounded) : null,
      onTap: () => _select(value),
    );
  }
}

class _ChangedFilterConnectionPage extends StatelessWidget {
  const _ChangedFilterConnectionPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Choose filter')),
    body: const SafeArea(
      child: Padding(
        padding: EdgeInsets.all(18),
        child: Text('Connection changed. Go back to reopen filters.'),
      ),
    ),
  );
}
