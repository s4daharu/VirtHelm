import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/offline_inventory.dart';
import 'cached_resource_details.dart';
import 'components.dart';
import 'inventory_browser_page.dart';
import 'node_page.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';

bool nodeInventoryLastObserved(AppController controller) =>
    !controller.isInventoryFresh || controller.refreshing;

// Keep the Home health warning order even when more than three nodes
// are visible. Full browsing puts starred nodes first without mutating
// the server inventory or guessing which duplicate row was intended.
typedef VisibleNode = ({Node node, bool? favorite});

Iterable<VisibleNode> orderedVisibleNodes(
  Inventory inventory,
  Set<String> favorites, {
  bool warningsFirst = false,
}) {
  final seen = <String>{};
  final duplicate = <String>{};
  for (final node in inventory.nodes) {
    if (!seen.add(node.name)) duplicate.add(node.name);
  }
  final starred = <VisibleNode>[];
  final others = <VisibleNode>[];
  for (final node in inventory.nodes) {
    final favorite =
        !duplicate.contains(node.name) && Node.canFavoriteName(node.name)
        ? favorites.contains(node.name)
        : null;
    (favorite == true ? starred : others).add((node: node, favorite: favorite));
  }
  final ordered = starred.followedBy(others);
  if (!warningsFirst) return ordered;
  return ordered
      .where((row) => row.node.status != 'online')
      .followedBy(ordered.where((row) => row.node.status == 'online'));
}

typedef _NodeRow = ({
  VisibleNode? live,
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
  Widget build(BuildContext context) => WatchBriefTheme(child: _buildBrowser());

  Widget _buildBrowser() => InventoryBrowserPage<_NodeRow>(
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
            for (final row in orderedVisibleNodes(
              inventory,
              controller.favoriteNodes,
            ))
              (live: row, cached: null, snapshot: null)
          else if (cached != null)
            for (final node in cached.nodes)
              (live: null, cached: node, snapshot: cached),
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
      final name = row.live?.node.name ?? row.cached!.name;
      final status = row.live?.node.status ?? row.cached!.status;
      return name.toLowerCase().contains(query) ||
          status.toLowerCase().contains(query);
    },
    rowBuilder: (context, row, isCurrent) {
      final live = row.live;
      if (live == null) {
        final scope = CachedDetailsScope(
          controller: controller,
          profileId: profileId,
          generation: generation,
          snapshot: row.snapshot!,
        );
        final cached = row.cached!;
        return NodeInventoryTile.cached(
          node: cached,
          watchBrief: true,
          onTap: !scope.isCurrent
              ? null
              : () {
                  if (isCurrent()) scope.openNode(context, cached);
                },
        );
      }
      return LiveNodeTile(
        controller: controller,
        row: live,
        profileId: profileId,
        generation: generation,
        watchBrief: true,
      );
    },
  );
}

class LiveNodeTile extends StatelessWidget {
  const LiveNodeTile({
    super.key,
    required this.controller,
    required this.row,
    required this.profileId,
    required this.generation,
    this.watchBrief = false,
  });

  final AppController controller;
  final VisibleNode row;
  final String? profileId;
  final int generation;
  final bool watchBrief;

  bool get _current =>
      controller.active?.id == profileId &&
      controller.connectionGeneration == generation;

  Future<void> _setFavorite(
    BuildContext context,
    String id,
    bool favorite,
  ) async {
    try {
      await controller.setNodeFavorite(
        row.node,
        favorite,
        expectedProfileId: id,
        generation: generation,
      );
    } catch (_) {
      if (context.mounted && _current) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update node favorites.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = profileId;
    final (:node, :favorite) = row;
    return NodeInventoryTile(
      node: node,
      lastObserved: nodeInventoryLastObserved(controller),
      showMetrics: controller.showNodeMetrics,
      watchBrief: watchBrief,
      favoriteButton: id == null || favorite == null
          ? null
          : IconButton(
              tooltip: favorite
                  ? 'Remove ${node.name} from node favorites'
                  : 'Add ${node.name} to node favorites',
              icon: Icon(
                favorite ? Icons.star_rounded : Icons.star_border_rounded,
              ),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => _setFavorite(context, id, !favorite),
            ),
      onTap: id == null
          ? null
          : () {
              if (!_current ||
                  controller.inventory?.nodes.contains(node) != true) {
                return;
              }
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NodePage(
                    controller: controller,
                    node: node,
                    profileId: id,
                    generation: generation,
                  ),
                ),
              );
            },
    );
  }
}

class NodeInventoryTile extends StatelessWidget {
  NodeInventoryTile({
    super.key,
    required Node node,
    required this.lastObserved,
    required bool showMetrics,
    this.watchBrief = false,
    this.favoriteButton,
    this.onTap,
  }) : name = node.name,
       status = node.status,
       cached = false,
       metrics = showMetrics ? node : null;

  NodeInventoryTile.cached({
    super.key,
    required OfflineInventoryNode node,
    this.watchBrief = false,
    this.onTap,
  }) : name = node.name,
       status = node.status,
       lastObserved = true,
       cached = true,
       favoriteButton = null,
       metrics = null;

  final String name;
  final String status;
  final bool lastObserved;
  final bool cached;
  final Node? metrics;
  // Home uses the same controls but keeps its existing preview layout.
  final bool watchBrief;
  final Widget? favoriteButton;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: watchBrief ? 4 : 14,
          vertical: 12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  cached ? Icons.history_rounded : Icons.dns_outlined,
                  color: watchBrief ? theme.colorScheme.secondary : null,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    name,
                    style: watchBrief
                        ? theme.textTheme.titleMedium
                        : theme.textTheme.titleSmall,
                  ),
                ),
                ?favoriteButton,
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
    );
    if (!watchBrief) return Card(clipBehavior: Clip.antiAlias, child: row);
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor)),
        ),
        child: row,
      ),
    );
  }
}
