import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'components.dart';
import 'inventory_browser_page.dart';
import 'storage_page.dart';
import 'theme.dart';

bool storageInventoryLastObserved(AppController controller) =>
    !controller.isInventoryFresh ||
    controller.refreshing ||
    controller.storageMessage != null;

enum _ReportedContentFilter {
  all('All storage', null),
  backup('Backup archives', 'backup'),
  vmDisks('VM disks', 'images'),
  containerVolumes('Container volumes', 'rootdir'),
  iso('ISO images', 'iso'),
  templates('Container templates', 'vztmpl');

  const _ReportedContentFilter(this.label, this.content);
  final String label;
  final String? content;

  bool includes(StoragePool pool) {
    final reported = content;
    return reported == null || pool.contentTypes.contains(reported);
  }
}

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
  _ReportedContentFilter _selection = _ReportedContentFilter.all;

  @override
  void didUpdateWidget(covariant StorageBrowserPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        oldWidget.profileId != widget.profileId ||
        oldWidget.generation != widget.generation) {
      _selection = _ReportedContentFilter.all;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final profileId = widget.profileId;
    final generation = widget.generation;
    final selection = _selection;
    bool current() =>
        mounted &&
        identical(widget.controller, controller) &&
        widget.profileId == profileId &&
        widget.generation == generation &&
        controller.active?.id == profileId &&
        controller.connectionGeneration == generation;
    return InventoryBrowserPage<StoragePool>(
      key: ValueKey((controller, profileId, generation)),
      controller: controller,
      profileId: profileId,
      generation: generation,
      label: 'Storage',
      resourceKey: 'storage',
      listHeading: 'Storage entries',
      searchLabel: 'Search storage',
      emptyTitle: 'No storage entries available',
      noMatchHelp: selection == _ReportedContentFilter.all
          ? 'Search by storage name, node, type or content, such as backup.'
          : 'Try another search or choose All storage to clear the content filter.',
      includes: selection == _ReportedContentFilter.all
          ? null
          : selection.includes,
      filterControl: InputDecorator(
        decoration: const InputDecoration(labelText: 'Reported content'),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<_ReportedContentFilter>(
            key: const Key('storage-content-filter'),
            value: selection,
            isExpanded: true,
            itemHeight: null,
            items: [
              for (final option in _ReportedContentFilter.values)
                DropdownMenuItem(value: option, child: Text(option.label)),
            ],
            onChanged: (option) {
              if (option == null || option == _selection || !current()) return;
              setState(() => _selection = option);
            },
          ),
        ),
      ),
      icon: Icons.storage_outlined,
      intro:
          'Entries are listed by node. A shared pool can appear on more than one node.',
      snapshot: () {
        final warning = controller.storageMessage;
        return (
          rows: controller.storages,
          evidence: storageInventoryLastObserved(controller)
              ? MessageCard(
                  key: const Key('storage-browser-evidence'),
                  title: warning != null
                      ? 'Storage data is incomplete'
                      : 'Last observed storage',
                  tone: MessageTone.warning,
                  text:
                      warning ??
                      'These entries are not a current assessment of capacity or availability.',
                )
              : null,
        );
      },
      matches: (storage, query) => [
        storage.id,
        storage.node,
        storage.type,
        ...storage.contentTypes,
      ].any((value) => value.toLowerCase().contains(query)),
      rowBuilder: (context, storage, isCurrent) => StorageInventoryTile(
        storage: storage,
        lastObserved: storageInventoryLastObserved(controller),
        onTap: () {
          if (!context.mounted ||
              !isCurrent() ||
              !current() ||
              ModalRoute.of(context)?.isCurrent != true ||
              _selection != selection ||
              !controller.storages.any((row) => identical(row, storage))) {
            return;
          }
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => StoragePage(
                controller: controller,
                storage: storage,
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
