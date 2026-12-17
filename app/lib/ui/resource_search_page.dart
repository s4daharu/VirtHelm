import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/inventory_search.dart';
import '../core/models.dart';
import 'components.dart';
import 'resource_navigation.dart';
import 'theme.dart';

class ResourceSearchPage extends StatelessWidget {
  const ResourceSearchPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final ForegroundReadSession session;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Resources')),
    body: SafeArea(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final profile = controller.active;
          final scope = controller.recentResourceScope;
          final inventory = controller.inventory;
          if (profile == null ||
              controller.resourceSearchSession != session ||
              (!controller.refreshing &&
                  (scope == null || inventory == null))) {
            return const EmptyState(
              icon: Icons.search_off_rounded,
              title: 'Search unavailable',
              body: 'Go back, refresh the inventory and reopen search.',
            );
          }
          final storageRows = controller.storages;
          return _SearchResults(
            profile: profile,
            inventory: scope == null ? null : inventory,
            storage: controller.hasCurrentCapacityStorage ? storageRows : null,
            open: (target) {
              if (!context.mounted ||
                  scope == null ||
                  inventory == null ||
                  ModalRoute.of(context)?.isCurrent != true ||
                  controller.recentResourceScope != scope) {
                return;
              }
              openCurrentResource(
                context,
                controller,
                profileId: profile.id,
                generation: session.connection.generation,
                inventory: inventory,
                storageRows: storageRows,
                target: target,
              );
            },
          );
        },
      ),
    ),
  );
}

class _SearchResults extends StatefulWidget {
  const _SearchResults({
    required this.profile,
    required this.inventory,
    required this.storage,
    required this.open,
  });

  final ConnectionProfile profile;
  final Inventory? inventory;
  final List<StoragePool>? storage;
  final ValueChanged<Object> open;

  @override
  State<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends State<_SearchResults> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  InventorySearch? _index;
  List<Object> _results = const [];

  @override
  void initState() {
    super.initState();
    _reindex();
  }

  @override
  void didUpdateWidget(_SearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.inventory, oldWidget.inventory) ||
        !identical(widget.storage, oldWidget.storage)) {
      _reindex();
    }
  }

  void _reindex() {
    final inventory = widget.inventory;
    _index = inventory == null
        ? null
        : InventorySearch(inventory, widget.storage ?? const []);
    _results = _index?.matches(_query.text) ?? const [];
  }

  void _filter(String text) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _results = _index?.matches(text) ?? const []);
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _results;
    final open = widget.open;
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: 1 + rows.length,
      itemBuilder: (context, position) {
        if (position == 0) return _header(context);
        final target = rows[position - 1];
        final icon = switch (target) {
          Node() => Icons.dns_outlined,
          StoragePool() => Icons.storage_rounded,
          Guest(kind: 'lxc') => Icons.inventory_2_outlined,
          _ => Icons.computer_outlined,
        };
        return Padding(
          key: ObjectKey(target),
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            onPressed: () {
              if (mounted && identical(rows, _results)) open(target);
            },
            child: Row(
              children: [
                Icon(icon),
                const SizedBox(width: 10),
                Expanded(child: Text(resourceLabel(target))),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        key: const Key('resource-search-field'),
        controller: _query,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        textInputAction: TextInputAction.search,
        onChanged: _filter,
        decoration: InputDecoration(
          labelText: 'Name or ID',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _query.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear resource search',
                  onPressed: () {
                    _query.clear();
                    _filter('');
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
      const SizedBox(height: 12),
      SectionHeading(
        title: widget.profile.name,
        trailing: _index == null ? 'REFRESHING' : '${_results.length} SHOWN',
      ),
      if (widget.profile.allowInvalidCertificates)
        Text(
          'TLS UNVERIFIED',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_index != null && widget.storage == null)
        const MessageCard(
          tone: MessageTone.warning,
          text: 'Storage excluded until a complete storage refresh.',
        ),
      if (_index?.omitted == true)
        const MessageCard(
          tone: MessageTone.warning,
          text: 'Resources with missing or ambiguous IDs are hidden.',
        ),
      if (_index != null && _results.isEmpty)
        const MessageCard(
          title: 'No matching resources',
          text: 'Search by guest name or VMID, node name or storage ID.',
        ),
    ],
  );
}
