import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import 'capacity_review_section.dart';
import 'app_lock_screen.dart';
import '../core/guest_list_filter.dart';
import '../core/guest_placement.dart';
import '../core/guest_saved_view.dart';
import '../core/home_layout.dart';
import '../core/incident_center.dart';
import '../core/models.dart';
import '../core/offline_inventory.dart';
import '../core/offline_overview.dart';
import '../core/task_audit.dart';
import '../core/task_history_filter.dart';
import 'backup_schedules_page.dart';
import 'cached_guests_panel.dart';
import 'cached_resource_details.dart';
import 'cluster_status_page.dart';
import 'components.dart';
import 'connect_page.dart';
import 'connections_page.dart';
import 'connection_switcher_page.dart';
import 'inventory_presentation.dart';
import 'guest_page.dart';
import 'guest_preset_page.dart';
import 'guest_placement_page.dart';
import 'guest_power_review_page.dart';
import 'home_workload_preview.dart';
import 'home_layout_editor.dart';
import 'incident_center_tab.dart';
import 'lxc_create_page.dart';
import 'node_browser_page.dart';
import 'qemu_create_page.dart';
import 'rejected_connection_recovery_page.dart';
import 'resource_navigation.dart';
import 'resource_search_page.dart';
import 'settings_page.dart';
import 'search_workspace.dart';
import 'storage_browser_page.dart';
import 'starred_resources.dart';
import 'storage_page.dart';
import 'theme.dart';
import 'task_details_page.dart';
import 'task_worker_repeats_page.dart';
import 'watch_brief_review.dart';
import 'watch_brief_theme.dart';

class ShellPage extends StatefulWidget {
  const ShellPage({super.key, required this.controller});
  final AppController controller;

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  late int selectedIndex;
  Object _workspaceActivation = Object();

  void _selectWorkspace(int index) {
    if (selectedIndex != index) {
      _workspaceActivation = Object();
      selectedIndex = index;
    }
  }

  var _searchOwner = SearchSourceOwner();
  String? _incidentNavigationTargetHash;
  IncidentReviewSession? _incidentNavigationSession;
  int _incidentNavigationEpoch = 0;

  @override
  void initState() {
    super.initState();
    final request = widget.controller.takeIncidentCenterNavigationRequest();
    selectedIndex = request == null ? 0 : 3;
    _incidentNavigationTargetHash = request?.targetHash;
    if (_incidentNavigationTargetHash != null) {
      _incidentNavigationSession = widget.controller.incidentReviewSession;
    }
    if (request != null) _incidentNavigationEpoch = 1;
    widget.controller.addListener(_handleControllerNavigation);
  }

  @override
  void didUpdateWidget(covariant ShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _searchOwner.retire();
      _searchOwner = SearchSourceOwner();
      oldWidget.controller.removeListener(_handleControllerNavigation);
      widget.controller.addListener(_handleControllerNavigation);
      _handleControllerNavigation();
    }
  }

  void _handleControllerNavigation() {
    final request = widget.controller.takeIncidentCenterNavigationRequest();
    if (request == null || !mounted) return;
    setState(() {
      _selectWorkspace(3);
      _incidentNavigationTargetHash = request.targetHash;
      _incidentNavigationSession = request.targetHash != null
          ? widget.controller.incidentReviewSession
          : null;
      _incidentNavigationEpoch++;
    });
  }

  @override
  void dispose() {
    _searchOwner.retire();
    widget.controller.removeListener(_handleControllerNavigation);
    super.dispose();
  }

  Future<void> _openSearch(
    AppController controller,
    ForegroundReadSession session,
    SearchSourceOwner owner,
  ) async {
    if (!mounted ||
        !owner.current ||
        !identical(controller, widget.controller)) {
      return;
    }
    final lock = AppLockScope.maybeOf(context);
    bool current() =>
        mounted &&
        owner.current &&
        identical(controller, widget.controller) &&
        identical(lock, AppLockScope.maybeOf(context)) &&
        lock?.accessible != false &&
        ModalRoute.of(context)?.isCurrent == true &&
        controller.recentResourceScope?.session == session;
    if (!current()) return;
    final selected = await Navigator.of(context).push<WorkspaceChoice>(
      MaterialPageRoute<WorkspaceChoice>(
        builder: (_) => ResourceSearchPage(
          controller: controller,
          session: session,
          owner: owner,
          lock: lock,
        ),
      ),
    );
    if (!mounted ||
        selected == null ||
        !current() ||
        controller.recentResourceScope != selected.scope) {
      return;
    }
    final tab = switch (selected.destination) {
      SearchWorkspace.guests => 1,
      SearchWorkspace.tasks => 2,
      SearchWorkspace.incidents => 3,
      SearchWorkspace.settings => 4,
      SearchWorkspace.connections => null,
    };
    if (tab != null) {
      setState(() => _selectWorkspace(tab));
    } else {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ConnectionsPage(controller: controller),
        ),
      );
    }
  }

  Future<void> _openConnectionSwitcher() async {
    final controller = widget.controller;
    final profileId = controller.active?.id;
    final generation = controller.connectionGeneration;
    final choice = await Navigator.of(context).push<ConnectionChoice>(
      MaterialPageRoute<ConnectionChoice>(
        builder: (_) => ConnectionSwitcherPage(controller: controller),
      ),
    );
    if (!mounted || widget.controller != controller || choice == null) return;
    if (choice.shortcut case final shortcut?) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => switch (shortcut) {
            ConnectionShortcut.manage => ConnectionsPage(
              controller: controller,
            ),
            ConnectionShortcut.add => ConnectPage(controller: controller),
          },
        ),
      );
      return;
    }
    final picked = choice.profile;
    if (picked == null || controller.active?.id == picked.id) return;
    final current = controller.profiles
        .where((p) => p.id == picked.id)
        .toList();
    if (controller.active?.id != profileId ||
        controller.connectionGeneration != generation ||
        current.length != 1 ||
        current.single.name != picked.name ||
        current.single.endpoint != picked.endpoint ||
        current.single.allowInvalidCertificates !=
            picked.allowInvalidCertificates) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connections changed. Reopen the switcher to review.'),
        ),
      );
      return;
    }
    await controller.activate(current.single);
  }

  @override
  Widget build(BuildContext context) => _buildScaffold(context);

  Widget _buildScaffold(BuildContext context) {
    final controller = widget.controller;
    final profile = controller.active;
    final searchSession = controller.recentResourceScope?.session;
    final searchOwner = _searchOwner;
    final activation = _workspaceActivation;
    final incidentNavigationEpoch = _incidentNavigationEpoch;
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
    final theme = Theme.of(context);
    final palette = WatchBriefPalette.of(context);
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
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
          IconButton(
            tooltip: 'Search resources and workspaces',
            icon: const Icon(Icons.search_rounded),
            onPressed: searchSession == null
                ? null
                : () => _openSearch(controller, searchSession, searchOwner),
          ),
          if (controller.validatingConnection || controller.refreshing)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: controller.validatingConnection
                      ? 'Checking connection'
                      : 'Refreshing inventory',
                ),
              ),
            )
          else
            IconButton(
              onPressed: controller.canRefreshManually
                  ? () => unawaited(controller.refreshManually())
                  : null,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: controller.canRetryConnection
                  ? 'Retry connection'
                  : 'Refresh inventory',
            ),
          IconButton(
            key: const Key('open-connection-switcher'),
            tooltip: 'Switch connection',
            icon: const Icon(Icons.dns_outlined),
            onPressed: _openConnectionSwitcher,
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
                : controller.refreshing
                ? 'Refreshing inventory'
                : controller.isInventoryFresh &&
                      controller.inventoryWarning != null
                ? 'Partial snapshot'
                : controller.inventoryLabel,
            fresh:
                controller.isInventoryFresh &&
                !controller.refreshing &&
                controller.inventoryWarning == null,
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
                  ownsHome: () =>
                      mounted &&
                      selectedIndex == 0 &&
                      identical(controller, widget.controller) &&
                      identical(_workspaceActivation, activation),
                  onOpenGuests: () => setState(() => _selectWorkspace(1)),
                  onOpenIncidents: () => setState(() => _selectWorkspace(3)),
                ),
                GuestInventoryTab(
                  controller: controller,
                  selected: selectedIndex == 1,
                  ownsSelection: () =>
                      mounted &&
                      selectedIndex == 1 &&
                      identical(_workspaceActivation, activation),
                  modalContext: this.context,
                ),
                _TasksTab(
                  key: ValueKey(
                    'tasks:${profile?.id}:${controller.connectionGeneration}',
                  ),
                  controller: controller,
                  isSelected: () => mounted && selectedIndex == 2,
                ),
                IncidentCenterTab(
                  key: ValueKey(
                    'incidents:${profile?.id}:${controller.connectionGeneration}:'
                    '$_incidentNavigationEpoch',
                  ),
                  controller: controller,
                  ownsHistory: () =>
                      mounted &&
                      selectedIndex == 3 &&
                      identical(controller, widget.controller) &&
                      identical(_workspaceActivation, activation) &&
                      incidentNavigationEpoch == _incidentNavigationEpoch,
                  notificationTargetHash:
                      _incidentNavigationSession != null &&
                          _incidentNavigationSession ==
                              controller.incidentReviewSession
                      ? _incidentNavigationTargetHash
                      : null,
                ),
                SettingsTab(
                  controller: controller,
                  selected: selectedIndex == 4,
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.navigationBarTheme.backgroundColor ?? palette.canvas,
          border: Border(top: BorderSide(color: palette.line)),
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
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: palette.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            NavigationBar(
              elevation: 0,
              surfaceTintColor: Colors.transparent,
              indicatorShape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              selectedIndex: selectedIndex,
              labelBehavior: compactNavigation
                  ? NavigationDestinationLabelBehavior.alwaysHide
                  : NavigationDestinationLabelBehavior.alwaysShow,
              height: compactNavigation ? 56 : null,
              onDestinationSelected: (value) =>
                  setState(() => _selectWorkspace(value)),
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
    final palette = WatchBriefPalette.of(context);
    final freshnessColor = fresh ? palette.link : palette.attention;
    return Container(
      key: const Key('shell-connection-context'),
      alignment: AlignmentDirectional.centerStart,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.line)),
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
  final bool Function() ownsHome;
  const _OverviewTab({
    required this.ownsHome,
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
    final live = controller.isInventoryFresh && !controller.refreshing;
    final partial = live && controller.inventoryWarning != null;
    final storageLastObserved = storageInventoryLastObserved(controller);
    final storageRows = controller.storages;
    const nodePreviewLimit = 3;
    final nodeCount = inv?.nodes.length ?? cachedInventory?.nodes.length ?? 0;
    final nodesLastObserved = nodeInventoryLastObserved(controller);
    final recent = controller.recentResources;
    final recentScope = recent.isEmpty ? null : controller.recentResourceScope;
    const storagePreviewLimit = 3;
    final scheme = Theme.of(context).colorScheme;
    final recoveryScope = controller.rejectedConnectionRecoveryScope;
    final profileId = controller.active?.id;
    final generation = controller.connectionGeneration;
    final cachedScope = cachedInventory == null || profileId == null
        ? null
        : CachedDetailsScope(
            controller: controller,
            profileId: profileId,
            generation: generation,
            snapshot: cachedInventory,
          );

    final workloads = inv == null
        ? null
        : summarizeHomeGuests(
            inv.guests,
            isFavorite: controller.isGuestFavorite,
          );
    final cachedWorkloads = cachedInventory == null
        ? null
        : summarizeCachedHomeGuests(cachedInventory.guests);
    final countGuests =
        workloads?.count ?? cachedWorkloads?.count ?? cached?.totalGuests ?? 0;
    final countRunning =
        workloads?.running ??
        cachedWorkloads?.running ??
        cached?.runningGuests ??
        0;
    final countStopped =
        workloads?.stopped ??
        cachedWorkloads?.stopped ??
        cached?.stoppedGuests ??
        0;
    final otherWorkloads = countGuests - countRunning - countStopped;
    final previewCount =
        workloads?.rows.length ?? cachedWorkloads?.rows.length ?? 0;
    final totalPreviewCandidates = workloads?.count ?? cachedWorkloads?.count;
    final previewClipped = previewCount < (totalPreviewCandidates ?? 0);
    final nodeOnline =
        inv?.nodes.where((n) => n.status == 'online').length ??
        cachedInventory?.onlineNodes ??
        cached?.onlineNodes ??
        0;
    return RefreshIndicator(
      onRefresh: controller.refreshManually,
      child: ListView(
        key: const Key('home-overview-list'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            controller.message!,
                            style: TextStyle(color: scheme.onErrorContainer),
                          ),
                          if (recoveryScope != null)
                            TextButton(
                              key: const Key('recover-rejected-connection'),
                              onPressed: () {
                                if (ModalRoute.of(context)?.isCurrent != true) {
                                  return;
                                }
                                final profile = controller.active;
                                final review = controller
                                    .beginRejectedConnectionRecovery(
                                      recoveryScope,
                                    );
                                if (profile == null || review == null) return;
                                unawaited(
                                  Navigator.of(context).push(
                                    RejectedConnectionRecoveryRoute(
                                      recovery: review,
                                      profileName: profile.name,
                                    ),
                                  ),
                                );
                              },
                              child: const Text('Replace saved API token'),
                            ),
                          if (controller.canRetryConnection)
                            TextButton(
                              onPressed: controller.refreshManually,
                              child: const Text('Retry connection'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (controller.active != null &&
              (controller.inventory != null ||
                  controller.incidents.isNotEmpty)) ...[
            _OverviewIncidentSummary(
              controller: controller,
              onTap: onOpenIncidents,
            ),
            const SizedBox(height: 18),
          ],
          const _HomeBriefLabel('02 / CLUSTER SNAPSHOT'),
          const SizedBox(height: 6),
          _HomeObservationCard(
            profile: controller.active,
            inventory: inv,
            cachedInventory: cachedInventory,
            cachedOverview: cached,
            live: live,
            partial: partial,
            inventoryWarning: controller.inventoryWarning,
            refreshing: controller.refreshing,
          ),
          const SizedBox(height: 8),
          SectionHeading(
            title: 'Infrastructure',
            trailing: partial
                ? 'PARTIAL SNAPSHOT'
                : live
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
                    ? '$nodeOnline / ${inv?.nodes.length ?? cachedInventory?.nodes.length ?? cached?.totalNodes ?? 0}'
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
              ),
            ],
          ),
          if (otherWorkloads > 0) ...[
            const SizedBox(height: 6),
            Text(
              otherWorkloads == 1
                  ? '1 workload has another or unknown state.'
                  : '$otherWorkloads workloads have other or unknown states.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          StarredResourcesEntry(controller: controller, ownsHome: ownsHome),
          if (profileId != null && inv != null && recent.isNotEmpty) ...[
            const SizedBox(height: 18),
            const SectionHeading(
              title: 'Recently opened',
              trailing: 'THIS SNAPSHOT',
            ),
            for (final (index, target) in recent.indexed) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                key: Key('home-recent-$index'),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
                onPressed: () {
                  if (controller.recentResourceScope != recentScope ||
                      !controller.recentResources.contains(target)) {
                    return;
                  }
                  openCurrentResource(
                    context,
                    controller,
                    profileId: profileId,
                    generation: generation,
                    inventory: inv,
                    storageRows: storageRows,
                    target: target,
                  );
                },
                child: Row(
                  children: [
                    const Icon(Icons.history_rounded),
                    const SizedBox(width: 8),
                    Expanded(child: Text(resourceLabel(target))),
                  ],
                ),
              ),
            ],
          ],
          if (controller.clusterStatusSession case final session?) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              key: const Key('open-cluster-status'),
              onPressed: () {
                if (controller.clusterStatusSession != session) return;
                unawaited(
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => ClusterStatusPage(
                        controller: controller,
                        session: session,
                      ),
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.hub_outlined),
              label: const Text('Cluster status'),
            ),
          ],
          if (controller.backupScheduleSession case final session?) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              key: const Key('open-backup-schedules'),
              onPressed: () {
                if (controller.backupScheduleSession != session) return;
                unawaited(
                  Navigator.of(context).push<void>(
                    BackupSchedulesRoute(
                      builder: (_) => BackupSchedulesPage(
                        controller: controller,
                        session: session,
                      ),
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.event_repeat_outlined),
              label: const Text('Backup schedules'),
            ),
          ],
          if (controller.storageMessage != null) ...[
            MessageCard(text: controller.storageMessage!),
            const SizedBox(height: 8),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('customize-home'),
              icon: const Icon(Icons.tune_rounded),
              label: const Text('Customize Home'),
              onPressed: () {
                final scope = controller.homeLayoutScope;
                final initial = controller.homeOrder;
                if (scope == null ||
                    !ownsHome() ||
                    ModalRoute.of(context)?.isCurrent != true ||
                    AppLockScope.maybeOf(context)?.accessible == false) {
                  return;
                }
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => HomeLayoutEditor(
                      controller: controller,
                      initial: initial,
                      scope: scope,
                      ownsHome: ownsHome,
                    ),
                  ),
                );
              },
            ),
          ),
          for (final section in controller.homeOrder.sections)
            ...switch (section) {
              HomePreviewSection.nodes => <Widget>[
                const SizedBox(height: 24),
                SectionHeading(
                  title: 'Nodes',
                  action: profileId != null && nodeCount > 0
                      ? TextButton.icon(
                          key: const Key('browse-nodes'),
                          icon: const Icon(Icons.arrow_forward_rounded),
                          iconAlignment: IconAlignment.end,
                          label: const Text('Browse nodes'),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => NodeBrowserPage(
                                controller: controller,
                                profileId: profileId,
                                generation: generation,
                              ),
                            ),
                          ),
                        )
                      : null,
                ),
                if (nodeCount > nodePreviewLimit ||
                    (nodeCount > 0 && nodesLastObserved))
                  Text(
                    [
                      if (inv == null)
                        'Cached / not live'
                      else if (nodesLastObserved)
                        'Last observed',
                      if (nodeCount > nodePreviewLimit)
                        'Showing $nodePreviewLimit of $nodeCount visible nodes'
                      else
                        '$nodeCount visible ${nodeCount == 1 ? 'node' : 'nodes'}',
                    ].join(' • '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 12),
                if (inv == null && cachedInventory == null)
                  const MessageCard(
                    text: 'Connect to load node health. Pull to refresh.',
                  )
                else if (nodeCount == 0)
                  MessageCard(
                    text: nodesLastObserved
                        ? 'No node entries were retained from the last snapshot.'
                        : 'No nodes are visible to this token. Review permissions.',
                  )
                else if (inv != null)
                  for (final row in orderedVisibleNodes(
                    inv,
                    controller.favoriteNodes,
                    warningsFirst: true,
                  ).take(nodePreviewLimit)) ...[
                    LiveNodeTile(
                      controller: controller,
                      row: row,
                      profileId: profileId,
                      generation: generation,
                    ),
                    const SizedBox(height: 8),
                  ]
                else
                  for (final node in cachedInventory!.nodes.take(
                    nodePreviewLimit,
                  )) ...[
                    NodeInventoryTile.cached(
                      key: ValueKey('offline-node-${node.name}'),
                      node: node,
                      onTap: cachedScope?.isCurrent == true
                          ? () => cachedScope!.openNode(context, node)
                          : null,
                    ),
                    const SizedBox(height: 8),
                  ],
              ],
              HomePreviewSection.workloads => <Widget>[
                const SizedBox(height: 22),
                _HomeBriefLabel(
                  workloads?.rows.any(controller.isGuestFavorite) == true
                      ? '03 / FAVORITE WORKLOADS FIRST'
                      : '03 / WORKLOAD PREVIEW',
                ),
                SectionHeading(
                  title: 'Workloads',
                  action: TextButton.icon(
                    key: const Key('browse-home-workloads'),
                    icon: const Icon(Icons.arrow_forward_rounded),
                    iconAlignment: IconAlignment.end,
                    onPressed: onOpenGuests,
                    label: const Text('Browse guests'),
                  ),
                ),
                if (previewCount > 0 &&
                    (inv == null ||
                        !live ||
                        controller.refreshing ||
                        previewClipped))
                  Text(
                    [
                      if (inv == null)
                        'Cached / not live'
                      else if (!live || controller.refreshing)
                        'Last observed',
                      if (previewClipped)
                        'Showing $previewCount of $totalPreviewCandidates visible workloads',
                    ].join(' • '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 8),
                if (workloads != null)
                  for (final guest in workloads.rows) ...[
                    _GuestTile(
                      guest: guest,
                      controller: controller,
                      homePreview: true,
                    ),
                    const SizedBox(height: 8),
                  ]
                else if (cachedWorkloads != null)
                  for (final guest in cachedWorkloads.rows) ...[
                    CachedGuestTile(
                      guest: guest,
                      onTap: cachedScope?.isCurrent == true
                          ? () => cachedScope!.openGuest(context, guest)
                          : null,
                    ),
                    const SizedBox(height: 8),
                  ],
                if (totalPreviewCandidates == 0)
                  MessageCard(
                    text: inv == null
                        ? 'No cached workloads. Templates are listed in Guests.'
                        : 'No workloads in this snapshot. Browse guests to see templates.',
                  )
                else if (totalPreviewCandidates == null)
                  const MessageCard(text: 'Connect to load the workload list.'),
              ],
              HomePreviewSection.storage => <Widget>[
                const SizedBox(height: 22),
                SectionHeading(
                  title: 'Storage',
                  action: profileId != null && storageRows.isNotEmpty
                      ? TextButton.icon(
                          key: const Key('browse-storage'),
                          icon: const Icon(Icons.arrow_forward_rounded),
                          iconAlignment: IconAlignment.end,
                          label: const Text('Browse storage'),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => StorageBrowserPage(
                                controller: controller,
                                profileId: profileId,
                                generation: generation,
                              ),
                            ),
                          ),
                        )
                      : null,
                ),
                if (storageRows.isNotEmpty)
                  Text(
                    [
                      if (storageLastObserved) 'Last observed or incomplete',
                      if (storageRows.length > storagePreviewLimit)
                        'Showing $storagePreviewLimit of ${storageRows.length} visible entries'
                      else
                        '${storageRows.length} visible ${storageRows.length == 1 ? 'entry' : 'entries'}',
                    ].join(' • '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 12),
                if (inv != null &&
                    controller.storages.isEmpty &&
                    controller.storageMessage == null)
                  MessageCard(
                    text: storageLastObserved
                        ? 'No storage entries were retained from the last snapshot.'
                        : 'No storage entries are visible to this token.',
                  )
                else
                  for (final storage in storageRows.take(
                    storagePreviewLimit,
                  )) ...[
                    StorageInventoryTile(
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
              ],
            },
          if (inv != null) ...[
            const SizedBox(height: 18),
            CapacityReviewSection(
              inventory: inv,
              storages: controller.storages,
              storageCurrent: controller.hasCurrentCapacityStorage,
              onOpen: profileId == null
                  ? null
                  : (signal) => openCurrentResource(
                      context,
                      controller,
                      profileId: profileId,
                      generation: generation,
                      inventory: inv,
                      storageRows: storageRows,
                      target: signal.target,
                    ),
              isTrusted:
                  controller.isInventoryFresh &&
                  controller.inventoryWarning == null &&
                  !controller.refreshing,
            ),
          ],
        ],
      ),
    );
  }
}

class _HomeObservationCard extends StatelessWidget {
  const _HomeObservationCard({
    required this.profile,
    required this.inventory,
    required this.cachedInventory,
    required this.cachedOverview,
    required this.live,
    required this.partial,
    required this.inventoryWarning,
    required this.refreshing,
  });

  final ConnectionProfile? profile;
  final Inventory? inventory;
  final OfflineInventorySnapshot? cachedInventory;
  final OfflineOverview? cachedOverview;
  final bool live;
  final bool partial;
  final String? inventoryWarning;
  final bool refreshing;

  @override
  Widget build(BuildContext context) {
    final (title, detail, icon) = switch ((
      inventory,
      cachedInventory,
      cachedOverview,
    )) {
      (final observation?, _, _) => (
        refreshing
            ? 'Refreshing inventory'
            : partial
            ? 'Partial live inventory'
            : live
            ? 'Live inventory'
            : 'Last observed inventory',
        '${refreshing || !live ? 'Previous observation' : 'Updated'} '
            '${formatAge(observation.fetchedAt)}.'
            '${inventoryWarning == null ? '' : '\n$inventoryWarning'}',
        live ? Icons.monitor_heart_outlined : Icons.history_rounded,
      ),
      (_, final cache?, _) => (
        'CACHED INVENTORY',
        'Last observed ${formatAge(cache.fetchedAt)}. Names and statuses only. '
            'Live metrics and actions require a fresh connection.',
        Icons.history_rounded,
      ),
      (_, _, final counts?) => (
        'CACHED COUNTS',
        'Last-known counts only, observed ${formatAge(counts.fetchedAt)}. '
            'Live metrics and actions require a fresh connection.',
        Icons.history_rounded,
      ),
      _ => (
        profile == null
            ? 'No active connection'
            : refreshing
            ? 'Loading inventory'
            : 'No live inventory',
        profile == null
            ? 'Choose a connection to load inventory.'
            : 'Node and workload counts are unavailable until a live read succeeds.',
        Icons.dns_outlined,
      ),
    };
    final palette = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Row(
      key: const Key('home-observation-summary'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: partial ? palette.attention : palette.link),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleSmall?.copyWith(color: palette.ink)),
              Text(
                detail,
                style: text.bodySmall?.copyWith(color: palette.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HomeBriefLabel extends StatelessWidget {
  const _HomeBriefLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: WatchBriefPalette.of(context).muted,
        fontWeight: FontWeight.w700,
        letterSpacing: 1,
      ),
    ),
  );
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
    // Use the same current, visible occurrence ledger as the inbox. A reviewed
    // occurrence remains evidence. Do not count local history or earlier rows.
    final current = controller.currentIncidentTriage;
    final count = watchBriefReviewCount(
      controller,
      current.where((record) => !record.isAcknowledged).length,
    );
    final critical = current
        .where(
          (record) =>
              record.incident.severity == CockpitIncidentSeverity.critical,
        )
        .length;
    final warnings = current.length - critical;
    final stale = !controller.isInventoryFresh || controller.refreshing;
    final incomplete =
        controller.inventoryWarning != null ||
        (controller.inventory?.malformedGuestRecords ?? 0) > 0 ||
        controller.serverTaskMessage != null ||
        controller.storageMessage != null;
    final palette = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      key: const Key('overview-incident-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _HomeBriefLabel('01 / LOCAL INCIDENT REVIEW'),
        const SizedBox(height: 7),
        Material(
          color: count != null && count > 0
              ? palette.attentionSurface
              : palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: palette.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            button: true,
            child: InkWell(
              onTap: onTap,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: BorderDirectional(
                    start: BorderSide(color: palette.accent, width: 4),
                  ),
                ),
                padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (count != null)
                          Text(
                            '$count',
                            key: const Key('home-review-count'),
                            style: text.displaySmall?.copyWith(
                              height: 1.1,
                              color: palette.ink,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        Text(
                          switch (count) {
                            null => 'Review count unavailable',
                            1 => 'Signal needs review',
                            _ => 'Signals need review',
                          },
                          style: text.titleMedium?.copyWith(
                            color: palette.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Review status is not cluster health.',
                      style: text.bodySmall?.copyWith(color: palette.muted),
                    ),
                    if (current.isNotEmpty)
                      Text(
                        'All current signals: $critical critical · $warnings ${warnings == 1 ? 'warning' : 'warnings'}',
                        style: text.bodySmall?.copyWith(color: palette.ink),
                      ),
                    if (stale)
                      Text(
                        'MAY BE STALE • Confirm with a clean refresh.',
                        style: text.bodySmall?.copyWith(
                          color: palette.attention,
                        ),
                      ),
                    if (incomplete)
                      Text(
                        'PARTIAL COVERAGE • Some data could not be read.',
                        style: text.bodySmall?.copyWith(
                          color: palette.attention,
                        ),
                      ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Open Incidents',
                          style: text.labelLarge?.copyWith(
                            color: palette.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 17,
                          color: palette.accent,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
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
  });
  final String title;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = WatchBriefPalette.of(context);
    return Semantics(
      container: true,
      label: '$title: $value',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: palette.line)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            child: Row(
              children: [
                Icon(icon, color: palette.link, size: 18),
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

class _GuestTile extends StatelessWidget {
  const _GuestTile({
    required this.guest,
    required this.controller,
    this.homePreview = false,
  });
  final Guest guest;
  final AppController controller;
  final bool homePreview;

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
    final generation = controller.connectionGeneration;
    final stacked =
        homePreview || MediaQuery.textScalerOf(context).scale(14) >= 21;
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
      lastObserved:
          !controller.isInventoryFresh ||
          (homePreview && controller.refreshing),
    );
    final identity = Text(
      '${guest.isTemplate ? 'TEMPLATE • ' : ''}'
      '${guest.kind.toUpperCase()} • ${guest.vmid} • ${guest.node}'
      '${homePreview || guest.pool == null ? '' : '\nPool: ${guest.pool}'}'
      '${homePreview || guest.tags.isEmpty ? '' : '\nTags: ${guest.tags.join(', ')}'}',
      maxLines: stacked ? null : 3,
      overflow: stacked ? null : TextOverflow.ellipsis,
    );
    final tile = ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      title: Text(
        guest.name,
        style: homePreview
            ? null
            : const TextStyle(fontWeight: FontWeight.w600),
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
    );
    if (homePreview) return Card(child: tile);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [tile, const Divider(height: 1, thickness: 1)],
    );
  }
}

class GuestInventoryTab extends StatefulWidget {
  const GuestInventoryTab({
    super.key,
    required this.controller,
    this.modalContext,
    this.selected = true,
    this.ownsSelection,
  });

  final AppController controller;

  final bool selected;
  final bool Function()? ownsSelection;

  /// The shell's context before the list's visual override. Filters, saved
  /// views and provisioning keep their existing route styling.
  final BuildContext? modalContext;
  @override
  State<GuestInventoryTab> createState() => _GuestInventoryTabState();
}

class _GuestInventoryTabState extends State<GuestInventoryTab> {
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
  Object _placementEpoch = Object();
  Object _placementLaunch = Object();
  AppLockController? _placementLock;
  GuestPlacementRoute? _placementRoute;

  void _retirePlacement() {
    _placementEpoch = Object();
    _placementRoute?.retire();
  }

  Future<void> _openPlacement({
    required AppController controller,
    required RecentResourceScope scope,
    required Inventory inventory,
    required List<Guest> guests,
    required Object epoch,
    required Object launch,
    required bool Function()? ownsSelection,
    required Set<String> favorites,
    required AppLockController? lock,
  }) async {
    if (!mounted || !identical(launch, _placementLaunch)) return;
    if (!identical(lock, AppLockScope.maybeOf(context))) return;
    bool sourceCurrent() =>
        mounted &&
        widget.selected &&
        (ownsSelection?.call() ?? true) &&
        identical(controller, widget.controller) &&
        identical(epoch, _placementEpoch) &&
        identical(lock, _placementLock) &&
        identical(controller.favoriteGuests, favorites) &&
        controller.guestPlacementRemaining(scope, inventory) != null;
    if (!sourceCurrent() ||
        lock?.accessible == false ||
        ModalRoute.of(context)?.isCurrent != true ||
        _placementRoute != null) {
      return;
    }
    final report = GuestPlacement.build(inventory, guests);
    final remaining = controller.guestPlacementRemaining(scope, inventory);
    if (remaining == null) return;
    if (report == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Placement could not be confirmed from this inventory.',
          ),
        ),
      );
      return;
    }
    final route = GuestPlacementRoute(
      app: controller,
      lock: lock,
      sourceCurrent: sourceCurrent,
      report: report,
      inventory: inventory,
      remaining: remaining,
    );
    setState(() {
      _placementLaunch = Object();
      _placementRoute = route;
    });
    final chosen = await Navigator.of(context).push<Guest>(route);
    if (!mounted) return;
    if (identical(_placementRoute, route)) _placementRoute = null;
    if (chosen == null ||
        !report.groups.any(
          (group) => group.rows.any((row) => identical(row.target, chosen)),
        ) ||
        !sourceCurrent() ||
        !route.valid ||
        !identical(lock, AppLockScope.maybeOf(context)) ||
        lock?.accessible == false ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    openCurrentResource(
      context,
      controller,
      profileId: scope.session.connection.profileId,
      generation: scope.session.connection.generation,
      inventory: inventory,
      storageRows: const [],
      target: chosen,
    );
  }

  @override
  void initState() {
    super.initState();
    profileId = widget.controller.active?.id;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lock = AppLockScope.maybeOf(context);
    if (!identical(lock, _placementLock)) {
      _retirePlacement();
      _placementLock = lock;
    }
  }

  @override
  void didUpdateWidget(covariant GuestInventoryTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        oldWidget.selected != widget.selected ||
        (oldWidget.selected && oldWidget.ownsSelection?.call() == false)) {
      _retirePlacement();
    }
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
    _retirePlacement();
    setState(() {
      activeViewId = null;
      update();
    });
  }

  void _applyView(SavedGuestView view) {
    _retirePlacement();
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
    _retirePlacement();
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
      context: widget.modalContext ?? context,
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
      context: widget.modalContext ?? context,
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
    final ownsSelection = widget.ownsSelection;
    final lock = AppLockScope.maybeOf(context);
    bool isCurrent() =>
        _isCurrentSession(id, generation) &&
        identical(widget.controller, controller);

    FocusScope.of(context).unfocus();
    final choice = await showModalBottomSheet<_GuestViewAction>(
      context: widget.modalContext ?? context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _GuestSavedViewsSheet(
        controller: controller,
        isSessionCurrent: isCurrent,
        activeViewId: activeViewId,
      ),
    );
    if (!context.mounted || choice == null || !isCurrent()) return;
    switch (choice.kind) {
      case _GuestViewActionKind.portable:
        final access = controller.guestPresetAccess;
        bool sourceCurrent() =>
            isCurrent() &&
            widget.selected &&
            (ownsSelection?.call() ?? true) &&
            identical(_placementLock, lock);
        if (!sourceCurrent() ||
            lock?.accessible == false ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        if (access == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'The current connection could not be identified uniquely. Check its local name and reopen Guests.',
              ),
            ),
          );
          return;
        }
        await Navigator.of(context).push(
          GuestPresetRoute(
            app: controller,
            access: access,
            lock: lock,
            ownsSource: sourceCurrent,
          ),
        );
      case _GuestViewActionKind.save:
        await _saveCurrentView(context);
      case _GuestViewActionKind.apply:
        if (_savedViewStillMatches(choice.view!)) {
          _applyView(choice.view!);
        } else {
          _viewChanged(context);
        }
      case _GuestViewActionKind.remove:
        await _deleteView(context, choice.view!);
    }
  }

  bool _sameSavedView(SavedGuestView current, SavedGuestView reviewed) {
    final expected = reviewed.toJson();
    final actual = current.toJson();
    return expected.length == actual.length &&
        expected.entries.every((entry) => actual[entry.key] == entry.value);
  }

  bool _savedViewStillMatches(SavedGuestView reviewed) {
    final matches = widget.controller.guestSavedViews.where(
      (view) => view.id == reviewed.id,
    );
    return matches.length == 1 && _sameSavedView(matches.single, reviewed);
  }

  void _viewChanged(BuildContext context) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Saved view changed. Reopen saved views to review it.'),
      ),
    );
  }

  Future<void> _saveCurrentView(BuildContext context) async {
    final scopedProfileId = profileId;
    if (scopedProfileId == null) return;
    final generation = widget.controller.connectionGeneration;
    final draft = SavedGuestView(
      id: '',
      name: '',
      search: query,
      status: filter,
      kind: kind,
      node: nodeFilter,
      tag: tagFilter,
      pool: poolFilter,
      sort: sort,
    );
    var viewName = '';
    final name = await showDialog<String>(
      context: widget.modalContext ?? context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Save guest view'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              autofocus: true,
              maxLength: maxSavedGuestViewNameLength,
              decoration: const InputDecoration(labelText: 'View name'),
              textInputAction: TextInputAction.done,
              onChanged: (value) => viewName = value,
              onSubmitted: (value) => Navigator.pop(dialogContext, value),
            ),
            const SizedBox(height: 6),
            const SectionHeading(title: 'Filters to save'),
            const SizedBox(height: 6),
            Text(_guestViewSummary(draft)),
          ],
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
    if (!context.mounted ||
        name == null ||
        !_isCurrentSession(scopedProfileId, generation)) {
      return;
    }
    try {
      final view = SavedGuestView.create(
        name: name,
        search: draft.search,
        status: draft.status,
        kind: draft.kind,
        node: draft.node,
        tag: draft.tag,
        pool: draft.pool,
        sort: draft.sort,
      );
      final sameName = widget.controller.guestSavedViews.where(
        (saved) => saved.name.toLowerCase() == view.name.toLowerCase(),
      );
      if (sameName.isNotEmpty) {
        if (sameName.length != 1) {
          _viewChanged(context);
          return;
        }
        final reviewed = sameName.single;
        final confirmed = await showDialog<bool>(
          context: widget.modalContext ?? context,
          builder: (dialogContext) => AlertDialog(
            scrollable: true,
            title: const Text('Replace saved view?'),
            content: Text(
              'Replace “${reviewed.name}” with the reviewed filters?\n\n'
              '${_guestViewSummary(view)}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Replace view'),
              ),
            ],
          ),
        );
        if (!context.mounted ||
            confirmed != true ||
            !_isCurrentSession(scopedProfileId, generation)) {
          return;
        }
        if (!_savedViewStillMatches(reviewed)) {
          _viewChanged(context);
          return;
        }
      }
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
    if (!_savedViewStillMatches(view)) {
      _viewChanged(context);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: widget.modalContext ?? context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Remove saved view?'),
        content: Text(
          'Remove “${view.name}” from this connection? '
          'No workloads will be changed.\n\n'
          '${_guestViewSummary(view)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove view'),
          ),
        ],
      ),
    );
    if (!context.mounted ||
        confirmed != true ||
        !_isCurrentSession(scopedProfileId, generation)) {
      return;
    }
    if (!_savedViewStillMatches(view)) {
      _viewChanged(context);
      return;
    }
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
    _retirePlacement();
    search.dispose();
    super.dispose();
  }

  List<Widget> _appliedRefinements(GuestListIndex index) {
    InputChip chip(String id, String label, VoidCallback remove) => InputChip(
      key: ValueKey('guest-applied-$id'),
      label: Text(label),
      deleteButtonTooltipMessage: 'Remove $id refinement',
      onDeleted: () => _manualChange(remove),
    );
    String named(String label, String value, List<String> visible) =>
        '$label: $value${visible.contains(value) ? '' : ' (not visible)'}';
    return [
      if (filter != 'all')
        chip('status', _guestStatusLabels[filter]!, () => filter = 'all'),
      if (kind != GuestKindFilter.all)
        chip(
          'type',
          kind == GuestKindFilter.qemu ? 'Type: VMs' : 'Type: Containers',
          () => kind = GuestKindFilter.all,
        ),
      if (nodeFilter case final node?)
        chip('node', named('Node', node, index.nodes), () => nodeFilter = null),
      if (tagFilter case final tag?)
        chip('tag', named('Tag', tag, index.tags), () => tagFilter = null),
      if (poolFilter case final pool?)
        chip('pool', named('Pool', pool, index.pools), () => poolFilter = null),
      if (sort != GuestSort.favorites)
        chip('sort', 'Sort: ${sort.label}', () => sort = GuestSort.favorites),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final inv = widget.controller.inventory;
    final controller = widget.controller;
    final cachedInventory = inv == null ? controller.cachedInventory : null;
    if (cachedInventory != null) {
      _indexedSource = null;
      _guestIndex = null;
      final id = controller.active?.id;
      final generation = controller.connectionGeneration;
      final scope = id == null
          ? null
          : CachedDetailsScope(
              controller: controller,
              profileId: id,
              generation: generation,
              snapshot: cachedInventory,
            );
      return CachedGuestsPanel(
        key: ValueKey((controller, id, generation)),
        snapshot: cachedInventory,
        onOpenGuest: scope?.isCurrent == true
            ? (guest) => scope!.openGuest(context, guest)
            : null,
        onRefresh: () async {
          if (mounted &&
              widget.controller == controller &&
              controller.active?.id == id &&
              controller.connectionGeneration == generation) {
            await controller.refresh();
          }
        },
      );
    }
    final source = (
      controller,
      controller.active?.id,
      controller.connectionGeneration,
      inv,
      controller.favoriteGuests,
    );
    if (_indexedSource != source) {
      _retirePlacement();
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
    final generation = controller.connectionGeneration;
    final reviewProfileId = profileId;
    final powerReview = reviewProfileId == null
        ? null
        : controller.powerReviewInventory(
            profileId: reviewProfileId,
            generation: generation,
          );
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
    final placementScope =
        widget.selected && inv != null && GuestPlacement.supports(inv)
        ? controller.recentResourceScope
        : null;
    final placementEpoch = _placementEpoch;
    final placementLaunch = _placementLaunch;
    final placementLock = _placementLock;
    final ownsSelection = widget.ownsSelection;
    final refinements = _appliedRefinements(index);
    final templates = filter == 'templates';
    final includesTemplates =
        !templates && guests.any((guest) => guest.isTemplate);
    final noun = templates
        ? guests.length == 1
              ? 'template'
              : 'templates'
        : includesTemplates
        ? guests.length == 1
              ? 'guest entry'
              : 'guest entries'
        : guests.length == 1
        ? 'workload'
        : 'workloads';
    return RefreshIndicator(
      onRefresh: widget.controller.refreshManually,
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
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Divider(height: 1, thickness: 1),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 16,
                          runSpacing: 4,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                '${guests.length} $noun',
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text(
                              inv == null
                                  ? 'No live data'
                                  : controller.refreshing
                                  ? 'Refreshing'
                                  : !controller.isInventoryFresh
                                  ? 'Last observed'
                                  : controller.inventoryWarning != null
                                  ? 'Partial snapshot'
                                  : 'Live',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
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
                    ],
                  ),
                ),
                if (placementScope != null &&
                    controller.guestPlacementRemaining(placementScope, inv!) !=
                        null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        key: const Key('guest-placement-open'),
                        onPressed: () => _openPlacement(
                          controller: controller,
                          scope: placementScope,
                          inventory: inv,
                          guests: guests,
                          epoch: placementEpoch,
                          launch: placementLaunch,
                          lock: placementLock,
                          ownsSelection: ownsSelection,
                          favorites: source.$5,
                        ),
                        icon: const Icon(Icons.account_tree_outlined),
                        label: const Text('View by reported node'),
                      ),
                    ),
                  ),
                if (powerReview != null &&
                    powerReview.guests.any((guest) => !guest.isTemplate))
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: TextButton.icon(
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('Review guest power'),
                        onPressed: () {
                          final id = reviewProfileId!;
                          if (!identical(
                            powerReview,
                            controller.powerReviewInventory(
                              profileId: id,
                              generation: generation,
                            ),
                          )) {
                            return;
                          }
                          Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => GuestPowerReviewPage(
                                controller: controller,
                                profileId: id,
                                generation: generation,
                                snapshot: powerReview,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                if (refinements.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                    child: Wrap(
                      key: const Key('guest-applied-refinements'),
                      spacing: 8,
                      runSpacing: 4,
                      children: refinements,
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
                  onPressed: widget.controller.canRefreshManually
                      ? widget.controller.refreshManually
                      : null,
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
                title: _hasActiveFilters
                    ? 'No matching guests'
                    : 'No visible guests',
                body: _hasActiveFilters
                    ? 'Remove a filter above or try another search.'
                    : 'This snapshot has no guest entries visible to the token.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _GuestTile(
                    guest: guests[index],
                    controller: widget.controller,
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
  required ForegroundReadSession? session,
  required bool Function() containsRow,
  required String node,
  required String upid,
  required String title,
}) {
  if (!context.mounted ||
      session == null ||
      controller.taskInspectionSession != session ||
      !containsRow()) {
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => TaskDetailsPage(
        controller: controller,
        entrySession: session,
        node: node,
        upid: upid,
        title: title,
      ),
    ),
  );
}

class _TasksTab extends StatefulWidget {
  const _TasksTab({
    super.key,
    required this.controller,
    required this.isSelected,
  });

  final AppController controller;
  final bool Function() isSelected;

  @override
  State<_TasksTab> createState() => _TasksTabState();
}

class _TasksTabState extends State<_TasksTab> {
  final search = TextEditingController();
  String query = '';
  String nodeFilter = '';
  String? operationFilter;
  TaskActorFilter actorFilter = anyTaskActor;
  List<RecentServerTask>? _indexedSource;
  TaskHistoryIndex? _taskHistory;
  TaskStartPeriod startPeriod = TaskStartPeriod.all;
  late DateTime _startAnchor;
  ServerTaskStateFilter stateFilter = ServerTaskStateFilter.all;

  bool get _hasActiveFilters =>
      query.trim().isNotEmpty ||
      nodeFilter.isNotEmpty ||
      operationFilter != null ||
      actorFilter.applied ||
      startPeriod != TaskStartPeriod.all ||
      stateFilter != ServerTaskStateFilter.all;

  void _clearFilters() {
    search.clear();
    setState(() {
      query = '';
      nodeFilter = '';
      operationFilter = null;
      actorFilter = anyTaskActor;
      startPeriod = TaskStartPeriod.all;
      stateFilter = ServerTaskStateFilter.all;
    });
  }

  static const _unknownActorLabel = 'Unknown actor';

  Future<void> _openTaskChoice({
    required String title,
    required String allLabel,
    required List<String> choices,
    required String? selected,
    required Key searchKey,
    required ValueChanged<String?> apply,
    String Function(String)? labelFor,
  }) async {
    final controller = widget.controller;
    final profile = controller.active?.id;
    final generation = controller.connectionGeneration;
    bool current() =>
        mounted &&
        identical(widget.controller, controller) &&
        controller.active?.id == profile &&
        controller.connectionGeneration == generation;
    FocusScope.of(context).unfocus();
    final result = await Navigator.of(context).push<({String? value})>(
      MaterialPageRoute(
        builder: (_) => AnimatedBuilder(
          animation: controller,
          builder: (context, _) => current()
              ? _FilterChoicePage(
                  title: title,
                  allLabel: allLabel,
                  choices: choices,
                  selected: selected,
                  searchKey: searchKey,
                  labelFor: labelFor,
                )
              : const _ChangedFilterConnectionPage(),
        ),
      ),
    );
    if (result == null || !current()) return;
    setState(() => apply(result.value));
  }

  Future<void> _openActorFilter(TaskHistoryIndex index) => _openTaskChoice(
    title: 'Actor',
    allLabel: 'All actors',
    choices: [
      ...index.actors,
      if (index.hasUnknownActor || actorFilter == unknownTaskActor)
        _unknownActorLabel,
      if (actorFilter.actor case final actor?)
        if (!index.actors.contains(actor)) actor,
    ],
    selected: actorFilter.applied
        ? actorFilter.actor ?? _unknownActorLabel
        : null,
    searchKey: const Key('task-actor-search'),
    apply: (value) {
      actorFilter = value == null
          ? anyTaskActor
          : value == _unknownActorLabel
          ? unknownTaskActor
          : (applied: true, actor: value);
    },
  );

  Future<void> _openNodeFilter(List<String> nodes, bool missingNode) =>
      _openTaskChoice(
        title: 'Node',
        allLabel: 'All nodes',
        choices: [...nodes, if (missingNode) nodeFilter],
        selected: nodeFilter.isEmpty ? null : nodeFilter,
        searchKey: const Key('task-node-search'),
        apply: (value) => nodeFilter = value ?? '',
      );

  Future<void> _openOperationFilter(TaskHistoryIndex index) => _openTaskChoice(
    title: 'Operation',
    allLabel: 'All operations',
    choices: [
      ...index.operations.keys,
      if (operationFilter case final operation?)
        if (!index.operations.containsKey(operation)) operation,
    ],
    selected: operationFilter,
    searchKey: const Key('task-operation-search'),
    labelFor: (operation) {
      final label = index.operations[operation];
      return label == null || label == operation
          ? operation
          : '$label ($operation)';
    },
    apply: (value) => operationFilter = value,
  );

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final inspectionSession = controller.taskInspectionSession;
    final repeatScope = widget.isSelected()
        ? controller.taskWorkerRepeatScope
        : null;
    final sessionTasks = controller.tasks;
    final serverTasks = controller.serverTasks;
    final audit = TaskAuditIndex(sessionTasks, serverTasks);
    if (!identical(_indexedSource, serverTasks)) {
      _indexedSource = serverTasks;
      _taskHistory = TaskHistoryIndex(serverTasks);
      _startAnchor = DateTime.now();
    }
    final index = _taskHistory!;
    final nodes = index.nodes;
    final missingNode = nodeFilter.isNotEmpty && !nodes.contains(nodeFilter);
    final missingActor =
        actorFilter.applied &&
        (actorFilter.actor == null
            ? !index.hasUnknownActor
            : !index.actors.contains(actorFilter.actor));
    final operation = operationFilter;
    final missingOperation =
        operation != null && !index.operations.containsKey(operation);
    final operationLabel = operation == null
        ? 'All operations'
        : missingOperation
        ? '$operation (not visible)'
        : index.operations[operation]!;
    final stateLabel = switch (stateFilter) {
      ServerTaskStateFilter.all => 'All states',
      ServerTaskStateFilter.running => 'Running',
      ServerTaskStateFilter.succeeded => 'Succeeded',
      ServerTaskStateFilter.failed => 'Failed',
      ServerTaskStateFilter.unknown => 'Unknown',
    };
    final nodeLabel = nodeFilter.isEmpty
        ? 'All nodes'
        : '$nodeFilter${missingNode ? ' (not visible)' : ''}';
    final actorLabel = !actorFilter.applied
        ? 'All actors'
        : '${actorFilter.actor ?? _unknownActorLabel}'
              '${missingActor ? ' (not visible)' : ''}';
    final profileId = controller.active?.id;
    final generation = controller.connectionGeneration;
    final selectedState = stateFilter;
    final selectedNode = nodeFilter;
    final selectedActor = actorFilter;
    final selectedStart = startPeriod;
    final startAnchor = _startAnchor;
    final refinements =
        <
          ({
            String name,
            String value,
            bool Function() stillSelected,
            VoidCallback clear,
          })
        >[
          if (selectedState != ServerTaskStateFilter.all)
            (
              name: 'State',
              value: stateLabel,
              stillSelected: () => stateFilter == selectedState,
              clear: () => stateFilter = ServerTaskStateFilter.all,
            ),
          if (selectedNode.isNotEmpty)
            (
              name: 'Node',
              value: nodeLabel,
              stillSelected: () => nodeFilter == selectedNode,
              clear: () => nodeFilter = '',
            ),
          if (selectedActor.applied)
            (
              name: 'Actor',
              value: actorLabel,
              stillSelected: () => actorFilter == selectedActor,
              clear: () => actorFilter = anyTaskActor,
            ),
          if (operation != null)
            (
              name: 'Operation',
              value: operationLabel,
              stillSelected: () => operationFilter == operation,
              clear: () => operationFilter = null,
            ),
          if (selectedStart != TaskStartPeriod.all)
            (
              name: 'Started',
              value: selectedStart.label,
              stillSelected: () =>
                  startPeriod == selectedStart && _startAnchor == startAnchor,
              clear: () => startPeriod = TaskStartPeriod.all,
            ),
        ];
    final selection = index.refine(
      search: query,
      node: nodeFilter,
      status: stateFilter,
      actor: actorFilter,
      operation: operation,
      startWindow: startPeriod.endingAt(_startAnchor),
    );
    final visible = selection.visible;
    final reading = controller.refreshing || controller.validatingConnection;
    final warning = controller.serverTaskMessage;
    // Keep source limits with the server result count and filters. If there
    // is no other task content, surface the notice directly in the brief.
    final warningInBrief =
        serverTasks.isEmpty && sessionTasks.isEmpty && !_hasActiveFilters;
    final empty =
        sessionTasks.isEmpty &&
        serverTasks.isEmpty &&
        warning == null &&
        !_hasActiveFilters;
    return RefreshIndicator(
      onRefresh: controller.refreshManually,
      child: CustomScrollView(
        key: const Key('task-history-scroll'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TaskHistoryBrief(
                    reading: reading && !empty,
                    lastObserved:
                        serverTasks.isNotEmpty && !controller.isInventoryFresh,
                    warning: warningInBrief ? warning : null,
                  ),
                  if (empty)
                    Padding(
                      padding: const EdgeInsets.only(top: 14, bottom: 22),
                      child: _TaskHistoryNotice(
                        icon: reading
                            ? Icons.sync_rounded
                            : Icons.receipt_long_outlined,
                        title: reading
                            ? 'Task history is loading'
                            : 'No recent tasks visible',
                        detail: reading
                            ? 'Wait for the current refresh to finish.'
                            : 'Pull to refresh. Task visibility depends on Proxmox permissions.',
                        action: reading
                            ? null
                            : FilledButton.tonalIcon(
                                onPressed: controller.canRefreshManually
                                    ? controller.refreshManually
                                    : null,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Refresh'),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (!empty) ...[
            if (serverTasks.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
                sliver: SliverToBoxAdapter(
                  child: _TaskSummaryBar(
                    counts: selection.counts,
                    selected: stateFilter,
                    onSelected: (state) {
                      FocusScope.of(context).unfocus();
                      setState(() => stateFilter = state);
                    },
                  ),
                ),
              ),
            if (sessionTasks.isNotEmpty) ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 0),
                sliver: SliverToBoxAdapter(
                  child: _TaskLedgerHeading(
                    section: '02 / TRACKED LOCALLY',
                    title: 'This session',
                    count: '${sessionTasks.length} TRACKED',
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                sliver: SliverList.builder(
                  itemCount: sessionTasks.length,
                  itemBuilder: (context, index) => _SessionTaskCard(
                    task: sessionTasks[index],
                    controller: controller,
                    inspectionSession: inspectionSession,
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
                    _TaskLedgerHeading(
                      section: sessionTasks.isEmpty
                          ? '02 / SERVER HISTORY'
                          : '03 / SERVER HISTORY',
                      title: 'Recent server tasks',
                      count: serverTasks.isEmpty
                          ? ''
                          : '${visible.length} OF ${serverTasks.length} VISIBLE',
                    ),
                    const SizedBox(height: 10),
                    if (warning != null && !warningInBrief) ...[
                      _TaskHistoryNotice(
                        icon: Icons.info_outline_rounded,
                        title: 'Task history has gaps',
                        detail: warning,
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (repeatScope != null) ...[
                      OutlinedButton.icon(
                        key: const Key('open-task-worker-repeats'),
                        onPressed: () {
                          if (!mounted ||
                              !identical(widget.controller, controller) ||
                              !widget.isSelected() ||
                              ModalRoute.of(context)?.isCurrent != true ||
                              !controller.isTaskWorkerRepeatCurrent(
                                repeatScope,
                              )) {
                            return;
                          }
                          FocusScope.of(context).unfocus();
                          openTaskWorkerRepeats(
                            context,
                            controller,
                            repeatScope,
                          );
                        },
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('Review repeated worker results'),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (serverTasks.isNotEmpty || _hasActiveFilters) ...[
                      TextField(
                        key: const Key('task-history-search'),
                        controller: search,
                        onChanged: (value) => setState(() => query = value),
                        textInputAction: TextInputAction.search,
                        autocorrect: false,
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
                      ExpansionTile(
                        key: const Key('task-refine-filters'),
                        tilePadding: EdgeInsets.zero,
                        shape: Border(
                          bottom: BorderSide(
                            color: WatchBriefPalette.of(context).line,
                          ),
                        ),
                        collapsedShape: Border(
                          bottom: BorderSide(
                            color: WatchBriefPalette.of(context).line,
                          ),
                        ),
                        leading: const Icon(Icons.filter_alt_outlined),
                        title: const Text('Refine recent tasks'),
                        onExpansionChanged: (expanded) {
                          if (expanded) FocusScope.of(context).unfocus();
                        },
                        subtitle: Text(
                          refinements.isEmpty
                              ? 'State, node, actor, operation and start time'
                              : '${refinements.length} active',
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 0,
                              end: 12,
                              bottom: 4,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text('State'),
                                DropdownButton<ServerTaskStateFilter>(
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
                              ],
                            ),
                          ),
                          ListTile(
                            key: const Key('task-node-filter'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Node'),
                            subtitle: Text(nodeLabel),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: nodes.isEmpty && !missingNode
                                ? null
                                : () => _openNodeFilter(nodes, missingNode),
                          ),
                          ListTile(
                            key: const Key('task-actor-filter'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Actor'),
                            subtitle: Text(actorLabel),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap:
                                index.actors.isEmpty &&
                                    !index.hasUnknownActor &&
                                    !actorFilter.applied
                                ? null
                                : () => _openActorFilter(index),
                          ),
                          ListTile(
                            key: const Key('task-operation-filter'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Operation'),
                            subtitle: Text(operationLabel),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: index.operations.isEmpty && operation == null
                                ? null
                                : () => _openOperationFilter(index),
                          ),
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text('Started'),
                                DropdownButton<TaskStartPeriod>(
                                  key: const Key('task-start-filter'),
                                  isExpanded: true,
                                  itemHeight: null,
                                  value: startPeriod,
                                  items: [
                                    for (final period in TaskStartPeriod.values)
                                      DropdownMenuItem(
                                        value: period,
                                        child: Text(period.label),
                                      ),
                                  ],
                                  onChanged: (period) {
                                    if (period == null) return;
                                    setState(() {
                                      startPeriod = period;
                                      _startAnchor = DateTime.now();
                                    });
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (refinements.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final filter in refinements)
                                OutlinedButton.icon(
                                  key: ValueKey(
                                    'task-remove-${filter.name.toLowerCase()}-filter',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(48, 48),
                                  ),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    '${filter.name}: ${filter.value}',
                                    semanticsLabel:
                                        'Remove ${filter.name.toLowerCase()} filter: ${filter.value}',
                                  ),
                                  onPressed: () {
                                    if (!mounted ||
                                        !identical(
                                          controller,
                                          widget.controller,
                                        ) ||
                                        controller.active?.id != profileId ||
                                        controller.connectionGeneration !=
                                            generation ||
                                        !filter.stillSelected()) {
                                      return;
                                    }
                                    setState(filter.clear);
                                    FocusScope.of(context).unfocus();
                                  },
                                ),
                            ],
                          ),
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
            if (serverTasks.isEmpty && warning == null && !reading)
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(18, 12, 18, 30),
                sliver: SliverToBoxAdapter(
                  child: _TaskHistoryNotice(
                    icon: Icons.receipt_long_outlined,
                    title: 'No server rows',
                    detail: 'No recent server tasks are visible to this token.',
                  ),
                ),
              )
            else if (serverTasks.isNotEmpty && visible.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
                sliver: SliverToBoxAdapter(
                  child: _TaskHistoryNotice(
                    icon: Icons.filter_alt_off_outlined,
                    title: 'No matches',
                    detail: missingNode || missingActor || missingOperation
                        ? 'No recent tasks match. A selected node, actor or operation is not visible in this snapshot.'
                        : 'No recent tasks match these filters. Clear filters or try another start time, state, node, actor, or operation.',
                  ),
                ),
              )
            else if (visible.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
                sliver: SliverList.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) => _ServerTaskCard(
                    task: visible[index],
                    controller: controller,
                    inspectionSession: inspectionSession,
                    matchesSession: audit.hasMatch(
                      visible[index].node,
                      visible[index].upid,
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

class _TaskHistoryBrief extends StatelessWidget {
  const _TaskHistoryBrief({
    required this.reading,
    required this.lastObserved,
    required this.warning,
  });

  final bool reading;
  final bool lastObserved;
  final String? warning;

  @override
  Widget build(BuildContext context) {
    final palette = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _HomeBriefLabel('01 / TASK REVIEW'),
        const SizedBox(height: 5),
        Text(
          'Worker activity',
          style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 3),
        Text(
          'This session and recent server tasks.',
          style: text.bodySmall?.copyWith(color: palette.muted),
        ),
        const SizedBox(height: 10),
        if (warning != null)
          _TaskHistoryNotice(
            icon: Icons.info_outline_rounded,
            title: 'Task history has gaps',
            detail: warning!,
          ),
        if (reading || lastObserved) ...[
          if (warning != null) const SizedBox(height: 8),
          Semantics(
            liveRegion: reading,
            child: Text(
              reading
                  ? 'Refreshing task history. Shown rows may be out of date.'
                  : 'Last observed rows. Current task history is not confirmed.',
              style: text.bodySmall?.copyWith(color: palette.attention),
            ),
          ),
        ],
      ],
    );
  }
}

class _TaskHistoryNotice extends StatelessWidget {
  const _TaskHistoryNotice({
    required this.icon,
    required this.title,
    required this.detail,
    this.action,
  });

  final IconData icon;
  final String title;
  final String detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: palette.accent, width: 2),
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 0, 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(icon, size: 20, color: palette.accent),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    liveRegion: true,
                    child: Text(
                      title,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    detail,
                    style: text.bodySmall?.copyWith(color: palette.muted),
                  ),
                  if (action != null) ...[const SizedBox(height: 8), action!],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskLedgerHeading extends StatelessWidget {
  const _TaskLedgerHeading({
    required this.section,
    required this.title,
    required this.count,
  });

  final String section;
  final String title;
  final String count;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(height: 1),
      const SizedBox(height: 9),
      _HomeBriefLabel(section),
      const SizedBox(height: 4),
      SectionHeading(title: title, trailing: count),
    ],
  );
}

enum _TaskResultTone { regular, attention, failed }

class _TaskLedgerRow extends StatelessWidget {
  const _TaskLedgerRow({
    required this.title,
    required this.location,
    required this.status,
    required this.statusIcon,
    required this.tone,
    required this.children,
    this.onTap,
  });

  final String title;
  final String location;
  final String status;
  final IconData statusIcon;
  final _TaskResultTone tone;
  final List<Widget> children;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    final resultColor = switch (tone) {
      _TaskResultTone.regular => palette.link,
      _TaskResultTone.attention => palette.attention,
      _TaskResultTone.failed => Theme.of(context).colorScheme.error,
    };
    final showChevron =
        onTap != null && MediaQuery.textScalerOf(context).scale(14) < 23;
    final content = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(0, 11, 0, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  location,
                  style: text.bodySmall?.copyWith(color: palette.muted),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: Icon(statusIcon, size: 16, color: resultColor),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        status,
                        semanticsLabel: 'Status: $status',
                        style: text.labelLarge?.copyWith(
                          color: resultColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                for (final child in children) ...[
                  const SizedBox(height: 4),
                  child,
                ],
              ],
            ),
          ),
          if (showChevron)
            ExcludeSemantics(
              child: Icon(Icons.chevron_right_rounded, color: palette.link),
            ),
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line)),
      ),
      child: onTap == null
          ? content
          : Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: onTap, child: content),
            ),
    );
  }
}

class _TaskSummaryBar extends StatelessWidget {
  const _TaskSummaryBar({
    required this.counts,
    required this.selected,
    required this.onSelected,
  });

  final Map<String, int> counts;
  final ServerTaskStateFilter selected;
  final ValueChanged<ServerTaskStateFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = WatchBriefPalette.of(context);
    final kinds = [
      (ServerTaskStateFilter.running, 'Running', palette.link),
      (ServerTaskStateFilter.succeeded, 'Succeeded', palette.link),
      (
        ServerTaskStateFilter.failed,
        'Failed',
        Theme.of(context).colorScheme.error,
      ),
      (ServerTaskStateFilter.unknown, 'Unknown', palette.muted),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _HomeBriefLabel('FILTER BY WORKER RESULT'),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (state, label, color) in kinds)
                  FilterChip(
                    key: ValueKey('task-summary-${state.name}'),
                    label: Text('$label ${counts[state.name] ?? 0}'),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    selected: selected == state,
                    backgroundColor: color.withValues(alpha: 0.09),
                    onSelected:
                        selected == state || (counts[state.name] ?? 0) > 0
                        ? (checked) => onSelected(
                            checked ? state : ServerTaskStateFilter.all,
                          )
                        : null,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionTaskCard extends StatelessWidget {
  const _SessionTaskCard({
    required this.task,
    required this.controller,
    required this.inspectionSession,
  });
  final TrackedTask task;
  final AppController controller;
  final ForegroundReadSession? inspectionSession;

  @override
  Widget build(BuildContext context) {
    final (icon, tone) = switch (task.outcome) {
      OperationOutcome.running || OperationOutcome.verifyingPlacement => (
        Icons.pending_actions_rounded,
        _TaskResultTone.regular,
      ),
      OperationOutcome.succeeded => (
        Icons.task_alt_rounded,
        _TaskResultTone.regular,
      ),
      OperationOutcome.failed => (
        Icons.error_outline_rounded,
        _TaskResultTone.failed,
      ),
      OperationOutcome.unknown => (
        Icons.help_outline_rounded,
        _TaskResultTone.attention,
      ),
    };
    return _TaskLedgerRow(
      title: task.title,
      location: '${task.node} • ${formatAge(task.startedAt)}',
      status: task.outcomeLabel,
      statusIcon: icon,
      tone: tone,
      children: [
        if (task.detail != null)
          Text(task.detail!, style: Theme.of(context).textTheme.bodySmall),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: inspectionSession == null
                ? null
                : () => _openTaskDetails(
                    context,
                    controller,
                    session: inspectionSession,
                    containsRow: () =>
                        controller.tasks.any((row) => identical(row, task)),
                    node: task.node,
                    upid: task.upid,
                    title: task.title,
                  ),
            icon: const Icon(Icons.list_alt_outlined),
            label: const Text('View details'),
          ),
        ),
      ],
    );
  }
}

class _ServerTaskCard extends StatelessWidget {
  const _ServerTaskCard({
    required this.task,
    required this.controller,
    required this.matchesSession,
    required this.inspectionSession,
  });
  final RecentServerTask task;
  final AppController controller;
  final bool matchesSession;
  final ForegroundReadSession? inspectionSession;

  (IconData, _TaskResultTone) get _result {
    // An unconfirmed HA request does not establish placement failure.
    if (task.operation == 'hamigrate' &&
        task.isDone &&
        task.exitStatus != 'OK') {
      return (Icons.help_outline_rounded, _TaskResultTone.attention);
    }
    return switch (task.stateLabel) {
      'running' => (Icons.sync_rounded, _TaskResultTone.regular),
      'succeeded' => (Icons.task_alt_rounded, _TaskResultTone.regular),
      'failed' => (Icons.error_outline_rounded, _TaskResultTone.failed),
      _ => (Icons.help_outline_rounded, _TaskResultTone.attention),
    };
  }

  @override
  Widget build(BuildContext context) {
    final started = task.startedAt;
    final resource = task.resourceId == null || task.resourceId!.isEmpty
        ? ''
        : ' • ${task.resourceId!}';
    void openDetails() => _openTaskDetails(
      context,
      controller,
      session: inspectionSession,
      containsRow: () =>
          controller.serverTasks.any((row) => identical(row, task)),
      node: task.node,
      upid: task.upid,
      title: task.operationLabel,
    );
    final (icon, tone) = _result;
    return _TaskLedgerRow(
      title: '${task.operationLabel}$resource',
      location:
          '${task.node} • '
          '${started == null ? 'time unavailable' : formatAge(started)}',
      status: task.workerStateLabel,
      statusIcon: icon,
      tone: tone,
      onTap: inspectionSession == null ? null : openDetails,
      children: [
        if (matchesSession)
          Text(
            'Tracked in this session',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        if (task.exitStatus != null)
          Text(
            'Exit: ${task.exitStatus!}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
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

String _guestViewSummary(SavedGuestView view) => [
  if (view.search.trim().isNotEmpty) 'Search: ${view.search}',
  if (view.status != 'all') 'Status: ${_guestStatusLabels[view.status]}',
  if (view.kind != GuestKindFilter.all)
    'Type: ${view.kind == GuestKindFilter.qemu ? 'VMs' : 'Containers'}',
  if (view.node case final node?) 'Node: $node',
  if (view.tag case final tag?) 'Tag: $tag',
  if (view.pool case final pool?) 'Pool: $pool',
  'Sort: ${view.sort.label}',
].join('\n');

enum _GuestProvisioning {
  qemu('Create VM', Icons.add_box_outlined),
  lxc('Create container', Icons.inventory_2_outlined);

  const _GuestProvisioning(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _GuestViewActionKind { save, apply, remove, portable }

class _GuestViewAction {
  const _GuestViewAction(this.kind, [this.view]);
  final _GuestViewActionKind kind;
  final SavedGuestView? view;
}

class _GuestSavedViewsSheet extends StatefulWidget {
  const _GuestSavedViewsSheet({
    required this.controller,
    required this.isSessionCurrent,
    required this.activeViewId,
  });

  final AppController controller;
  final bool Function() isSessionCurrent;
  final String? activeViewId;

  @override
  State<_GuestSavedViewsSheet> createState() => _GuestSavedViewsSheetState();
}

class _GuestSavedViewsSheetState extends State<_GuestSavedViewsSheet> {
  final _search = TextEditingController();

  String get _query => _search.text.trim().toLowerCase();

  bool _matches(SavedGuestView view, String query) =>
      view.name.toLowerCase().contains(query);

  bool get _canInteract =>
      mounted &&
      widget.isSessionCurrent() &&
      ModalRoute.of(context)?.isCurrent == true;

  void _choose(_GuestViewActionKind kind, [SavedGuestView? view]) {
    if (!_canInteract || (view != null && !_matches(view, _query))) return;
    Navigator.of(context).pop(_GuestViewAction(kind, view));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final current = widget.isSessionCurrent();
      final all = current
          ? widget.controller.guestSavedViews
          : const <SavedGuestView>[];
      final previousText = _search.text;
      final query = _query;
      final visible = query.isEmpty
          ? all
          : all.where((view) => _matches(view, query)).toList(growable: false);
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: _GuestControlsSheet(
          title: 'Saved guest views',
          children: [
            if (!current)
              const Text('The connection changed. Reopen saved views.')
            else ...[
              ListTile(
                leading: const Icon(Icons.bookmark_add_outlined),
                title: const Text('Save current view'),
                onTap: () => _choose(_GuestViewActionKind.save),
              ),
              if (all.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('No saved views on this connection.'),
                )
              else ...[
                const SizedBox(height: 8),
                TextField(
                  key: const Key('guest-saved-view-search'),
                  controller: _search,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Find saved views',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: previousText.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear saved view search',
                            onPressed: () {
                              if (_canInteract &&
                                  _search.text == previousText) {
                                setState(_search.clear);
                              }
                            },
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ),
                if (query.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        '${visible.length} of ${all.length} saved views',
                      ),
                    ),
                  ),
                if (visible.isEmpty) const Text('No saved view names match.'),
                for (final view in visible)
                  ListTile(
                    key: ValueKey('guest-saved-view-${view.id}'),
                    selected: widget.activeViewId == view.id,
                    title: Text(view.name),
                    subtitle: Text(_guestViewSummary(view)),
                    onTap: () => _choose(_GuestViewActionKind.apply, view),
                    trailing: IconButton(
                      tooltip: 'Remove saved view ${view.name}',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () =>
                          _choose(_GuestViewActionKind.remove, view),
                    ),
                  ),
              ],
              ListTile(
                leading: const Icon(Icons.import_export),
                title: const Text('Transfer a filter preset'),
                onTap: () => _choose(_GuestViewActionKind.portable),
              ),
            ],
          ],
        ),
      );
    },
  );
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
    this.labelFor,
    this.searchKey = const Key('guest-dimension-search'),
  });

  final String title;
  final String allLabel;
  final List<String> choices;
  final String? selected;
  final String Function(String)? labelFor;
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
    String label(String value) => widget.labelFor?.call(value) ?? value;
    final choices = _query.isEmpty
        ? widget.choices
        : widget.choices
              .where(
                (value) =>
                    value.toLowerCase().contains(_query) ||
                    label(value).toLowerCase().contains(_query),
              )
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
                  return _choice(label(value), value);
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
