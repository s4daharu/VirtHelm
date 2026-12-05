import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/offline_inventory.dart';
import 'cached_resource_details.dart';
import 'components.dart';
import 'inventory_browser_page.dart';
import 'node_page.dart';
import 'theme.dart';

bool nodeInventoryLastObserved(AppController controller) =>
    !controller.isInventoryFresh || controller.refreshing;

typedef _NodeRow = ({
  Node? node,
  OfflineInventoryNode? cached,
  OfflineInventorySnapshot? snapshot,
});

class NodeBrowserPage extends StatelessWidget {
  const NodeBrowserPage({
    super.key,
    required this.controller,
    required this.profileId,
    required this.generation,
  });

  final AppController controller;
  final String profileId;
  final int generation;

  @override
  Widget build(BuildContext context) => InventoryBrowserPage<_NodeRow>(
    key: ValueKey((controller, profileId, generation)),
    controller: controller,
    profileId: profileId,
    generation: generation,
    label: 'Nodes',
    resourceKey: 'node',
    listHeading: 'Visible nodes',
    searchLabel: 'Search nodes',
    emptyTitle: 'No nodes available',
    noMatchHelp: 'Search by node name or reported status, such as offline.',
    icon: Icons.dns_outlined,
    snapshot: () {
      final inventory = controller.inventory;
      final cached = inventory == null ? controller.cachedInventory : null;
      return (
        rows: [
          if (inventory != null)
            for (final node in inventory.nodes)
              (node: node, cached: null, snapshot: null)
          else if (cached != null)
            for (final node in cached.nodes)
              (node: null, cached: node, snapshot: cached),
        ],
        evidence: nodeInventoryLastObserved(controller)
            ? MessageCard(
                key: const Key('node-browser-evidence'),
                title: cached != null
                    ? 'Cached node list'
                    : 'Last observed nodes',
                tone: MessageTone.warning,
                text: cached != null
                    ? 'Open a saved node summary. Live metrics and actions are unavailable.'
                    : 'Statuses and metrics do not confirm current node health.',
              )
            : null,
      );
    },
    matches: (row, query) {
      final name = row.node?.name ?? row.cached!.name;
      final status = row.node?.status ?? row.cached!.status;
      return name.toLowerCase().contains(query) ||
          status.toLowerCase().contains(query);
    },
    rowBuilder: (context, row, isCurrent) {
      final node = row.node;
      if (node == null) {
        final scope = CachedDetailsScope(
          controller: controller,
          profileId: profileId,
          generation: generation,
          snapshot: row.snapshot!,
        );
        final cached = row.cached!;
        return NodeInventoryTile.cached(
          node: cached,
          onTap: !scope.isCurrent
              ? null
              : () {
                  if (isCurrent()) scope.openNode(context, cached);
                },
        );
      }
      return NodeInventoryTile(
        node: node,
        lastObserved: nodeInventoryLastObserved(controller),
        showMetrics: controller.showNodeMetrics,
        onTap: () {
          if (!isCurrent()) return;
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => NodePage(
                controller: controller,
                node: node,
                profileId: profileId,
                generation: generation,
              ),
            ),
          );
        },
      );
    },
  );
}

class NodeInventoryTile extends StatelessWidget {
  NodeInventoryTile({
    super.key,
    required Node node,
    required this.lastObserved,
    required bool showMetrics,
    this.onTap,
  }) : name = node.name,
       status = node.status,
       cached = false,
       metrics = showMetrics ? node : null;

  NodeInventoryTile.cached({
    super.key,
    required OfflineInventoryNode node,
    this.onTap,
  }) : name = node.name,
       status = node.status,
       lastObserved = true,
       cached = true,
       metrics = null;

  final String name;
  final String status;
  final bool lastObserved;
  final bool cached;
  final Node? metrics;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    cached ? Icons.history_rounded : Icons.dns_outlined,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(name, style: theme.textTheme.titleSmall),
                  ),
                  if (onTap != null) const Icon(Icons.chevron_right_rounded),
                ],
              ),
              const SizedBox(height: 6),
              StatusChip(status: status, lastObserved: lastObserved),
              if (cached) ...[
                const SizedBox(height: 6),
                Text(
                  'CACHED / NOT LIVE • metrics unavailable',
                  style: theme.textTheme.bodySmall,
                ),
              ] else if (metrics case final node?) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text('CPU ${formatPercent(node.cpu)}'),
                    Text('RAM ${formatBytes(node.mem)}'),
                    Text('Uptime ${formatUptime(node.uptime)}'),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
