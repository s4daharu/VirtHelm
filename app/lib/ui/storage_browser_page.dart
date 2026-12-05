import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'components.dart';
import 'storage_page.dart';
import 'theme.dart';

bool storageInventoryLastObserved(AppController controller) =>
    !controller.isInventoryFresh ||
    controller.refreshing ||
    controller.storageMessage != null;

class StorageBrowserPage extends StatefulWidget {
  const StorageBrowserPage({
    super.key,
    required this.controller,
    required this.profileId,
    required this.generation,
  });

  final AppController controller;
  final String profileId;
  final int generation;

  @override
  State<StorageBrowserPage> createState() => _StorageBrowserPageState();
}

class _StorageBrowserPageState extends State<StorageBrowserPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';

  bool get _current =>
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _matches(StoragePool storage, String query) =>
      query.isEmpty ||
      [
        storage.id,
        storage.node,
        storage.type,
        ...storage.contentTypes,
      ].any((value) => value.toLowerCase().contains(query));

  void _open(StoragePool storage) {
    if (!_current) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StoragePage(
          controller: widget.controller,
          storage: storage,
          profileId: widget.profileId,
          generation: widget.generation,
        ),
      ),
    );
  }

  void _updateQuery(String query) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _query = query);
  }

  void _clear() {
    _search.clear();
    _updateQuery('');
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Storage')),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          if (!_current) {
            return const SafeArea(
              child: EmptyState(
                icon: Icons.storage_outlined,
                title: 'Storage view expired',
                body:
                    'Return to Home and reopen Storage for the current connection.',
              ),
            );
          }

          final rows = controller.storages;
          final query = _query.trim().toLowerCase();
          final visible = query.isEmpty
              ? rows
              : rows.where((storage) => _matches(storage, query)).toList();
          final lastObserved = storageInventoryLastObserved(controller);
          final warning = controller.storageMessage;
          return SafeArea(
            child: RefreshIndicator(
              onRefresh: () async {
                if (_current) await controller.refresh();
              },
              child: CustomScrollView(
                key: const Key('storage-browser-list'),
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Entries are listed by node. A shared pool can appear on more than one node.',
                          ),
                          const SizedBox(height: 12),
                          if (lastObserved) ...[
                            MessageCard(
                              key: const Key('storage-browser-evidence'),
                              title: warning != null
                                  ? 'Storage data is incomplete'
                                  : 'Last observed storage',
                              tone: MessageTone.warning,
                              text:
                                  warning ??
                                  'These entries are not a current assessment of capacity or availability.',
                            ),
                            const SizedBox(height: 12),
                          ],
                          TextField(
                            key: const Key('storage-browser-search'),
                            controller: _search,
                            autocorrect: false,
                            textInputAction: TextInputAction.search,
                            onChanged: _updateQuery,
                            decoration: InputDecoration(
                              labelText: 'Search storage',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear storage search',
                                      onPressed: _clear,
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SectionHeading(
                            title: 'Storage entries',
                            trailing:
                                '${visible.length} OF ${rows.length} VISIBLE',
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (visible.isEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
                      sliver: SliverToBoxAdapter(
                        child: EmptyState(
                          icon: Icons.storage_outlined,
                          title: rows.isEmpty
                              ? 'No storage entries available'
                              : 'No matching entries',
                          body: rows.isEmpty
                              ? 'Pull to refresh. Storage visibility depends on the connection and token permissions.'
                              : 'Search by storage name, node, type or content, such as backup.',
                          action: query.isEmpty
                              ? null
                              : TextButton(
                                  onPressed: _clear,
                                  child: const Text('Clear search'),
                                ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
                      sliver: SliverList.builder(
                        itemCount: visible.length,
                        itemBuilder: (_, index) {
                          final storage = visible[index];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: StorageInventoryTile(
                              storage: storage,
                              lastObserved: lastObserved,
                              onTap: () => _open(storage),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class StorageInventoryTile extends StatelessWidget {
  const StorageInventoryTile({
    super.key,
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
                '${storage.node} • ${storage.type}'
                '${storage.shared == true ? ' • Shared' : ''}',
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
              if (usage != null) ...[
                const SizedBox(height: 8),
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: usage,
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(8),
                    color: lastObserved
                        ? Theme.of(context).colorScheme.outline
                        : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
