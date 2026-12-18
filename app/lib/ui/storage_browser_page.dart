import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'backup_ledger_row.dart';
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

enum _ReportedStatusFilter {
  any('Any status', null),
  active('Active', 'active'),
  inactive('Inactive', 'inactive'),
  disabled('Disabled', 'disabled'),
  enabled('Enabled', 'enabled'),
  unknown('Unknown', 'unknown');

  const _ReportedStatusFilter(this.label, this.state);
  final String label;
  final String? state;

  bool includes(StoragePool row) => state == null || row.stateLabel == state;
}

typedef _NodeChoice = ({String? node});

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
  _ReportedStatusFilter _status = _ReportedStatusFilter.any;
  String? _node;
  int _filterRevision = 0;

  @override
  void didUpdateWidget(covariant StorageBrowserPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        oldWidget.profileId != widget.profileId ||
        oldWidget.generation != widget.generation) {
      _selection = _ReportedContentFilter.all;
      _status = _ReportedStatusFilter.any;
      _node = null;
      _filterRevision++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final profileId = widget.profileId;
    final generation = widget.generation;
    final selection = _selection;
    final status = _status;
    final node = _node;
    final revision = _filterRevision;
    final filtered =
        selection != _ReportedContentFilter.all ||
        status != _ReportedStatusFilter.any ||
        node != null;

    bool current() =>
        mounted &&
        identical(widget.controller, controller) &&
        widget.profileId == profileId &&
        widget.generation == generation &&
        controller.active?.id == profileId &&
        controller.connectionGeneration == generation;
    void changeFilter(VoidCallback change) {
      if (!current() || _filterRevision != revision) return;
      setState(() {
        change();
        _filterRevision++;
      });
    }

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
      noMatchHelp: filtered
          ? 'Try another search or clear a filter using All storage, All nodes or Any status.'
          : 'Search by storage name, node, type or content, such as backup.',
      includes: filtered
          ? (row) =>
                selection.includes(row) &&
                status.includes(row) &&
                (node == null || row.node == node)
          : null,
      filterControl: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StorageFilterControl<_ReportedContentFilter>(
            fieldKey: const Key('storage-content-filter'),
            title: 'Reported content',
            value: selection,
            choices: _ReportedContentFilter.values,
            label: (option) => option.label,
            onSelected: (option) => changeFilter(() => _selection = option),
          ),
          ExpansionTile(
            key: const Key('storage-refine-filters'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            leading: const Icon(Icons.filter_alt_outlined),
            title: const Text('Refine by node or status'),
            subtitle: Text('${node ?? 'All nodes'} • ${status.label}'),
            children: [
              AnimatedBuilder(
                animation: controller,
                builder: (context, _) {
                  final nodes = <String>{
                    // Hold a selected node when it drops out of the snapshot.
                    // Keep the filter exact until the operator clears it.
                    ?node,
                    for (final row in controller.storages) row.node,
                  }.toList()..sort();
                  return _StorageFilterControl<_NodeChoice>(
                    fieldKey: const Key('storage-node-filter'),
                    title: 'Exact node',
                    value: (node: node),
                    choices: [
                      (node: null),
                      for (final name in nodes) (node: name),
                    ],
                    label: (choice) => choice.node ?? 'All nodes',
                    onSelected: (choice) {
                      final name = choice.node;
                      if (name != null &&
                          !controller.storages.any((row) => row.node == name)) {
                        return;
                      }
                      changeFilter(() => _node = name);
                    },
                  );
                },
              ),
              const SizedBox(height: 8),
              _StorageFilterControl<_ReportedStatusFilter>(
                fieldKey: const Key('storage-status-filter'),
                title: 'Reported status',
                value: status,
                choices: _ReportedStatusFilter.values,
                label: (option) => option.label,
                onSelected: (option) => changeFilter(() => _status = option),
              ),
              const SizedBox(height: 8),
              const Text(
                'Matches status in the loaded snapshot, not live availability.',
              ),
            ],
          ),
        ],
      ),
      icon: Icons.storage_outlined,
      intro: const BackupBriefLead(
        eyebrow: 'STORAGE / READ ONLY',
        icon: Icons.storage_outlined,
        title: 'Storage by node',
        description:
            'Entries are listed by node. A shared pool can appear on more than one node.',
      ),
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
        browserRow: true,
        lastObserved: storageInventoryLastObserved(controller),
        onTap: () {
          if (!context.mounted ||
              !isCurrent() ||
              !current() ||
              ModalRoute.of(context)?.isCurrent != true ||
              _filterRevision != revision ||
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

class _StorageFilterControl<T extends Object> extends StatelessWidget {
  const _StorageFilterControl({
    required this.fieldKey,
    required this.title,
    required this.value,
    required this.choices,
    required this.label,
    required this.onSelected,
  });

  final Key fieldKey;
  final String title;
  final T value;
  final List<T> choices;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(labelText: title),
    child: Semantics(
      label: title,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: fieldKey,
          value: value,
          isExpanded: true,
          itemHeight: null,
          items: [
            for (final option in choices)
              DropdownMenuItem(value: option, child: Text(label(option))),
          ],
          onChanged: (option) {
            if (option != null && option != value) onSelected(option);
          },
        ),
      ),
    ),
  );
}

class StorageInventoryTile extends StatelessWidget {
  const StorageInventoryTile({
    super.key,
    required this.storage,
    required this.lastObserved,
    this.onTap,
    this.browserRow = false,
  });
  // Keep the compact Home preview unchanged.
  final bool browserRow;
  final StoragePool storage;
  final bool lastObserved;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final usage = storage.usageFraction;
    final capacity = storage.used == null && storage.total == null
        ? 'Capacity unavailable'
        : '${formatBytes(storage.used)} / ${formatBytes(storage.total)} used';
    final row = InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: browserRow ? 4 : 14,
          vertical: browserRow ? 12 : 10,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.storage_outlined,
                  size: 20,
                  color: browserRow
                      ? Theme.of(context).colorScheme.secondary
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    storage.id,
                    style: browserRow
                        ? Theme.of(context).textTheme.titleMedium
                        : Theme.of(context).textTheme.titleSmall,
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
                  borderRadius: BorderRadius.circular(browserRow ? 2 : 8),
                  color: lastObserved
                      ? Theme.of(context).colorScheme.outline
                      : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return browserRow
        ? BackupLedgerRow(child: row)
        : Card(clipBehavior: Clip.antiAlias, child: row);
  }
}
