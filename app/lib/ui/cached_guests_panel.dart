import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/offline_inventory.dart';
import 'components.dart';
import 'theme.dart';

enum _CachedGuestFilter {
  all('All'),
  vms('VMs'),
  containers('Containers'),
  templates('Templates');

  const _CachedGuestFilter(this.label);
  final String label;

  bool includes(OfflineInventoryGuest guest) => switch (this) {
    all => true,
    vms => !guest.isTemplate && guest.kind == 'qemu',
    containers => !guest.isTemplate && guest.kind == 'lxc',
    templates => guest.isTemplate,
  };
}

typedef _CachedGuestRow = ({
  OfflineInventoryGuest guest,
  String name,
  String node,
  String vmid,
});

class CachedGuestsPanel extends StatefulWidget {
  const CachedGuestsPanel({
    super.key,
    required this.snapshot,
    required this.onRefresh,
    this.onOpenGuest,
  });

  final OfflineInventorySnapshot snapshot;
  final Future<void> Function() onRefresh;
  final ValueChanged<OfflineInventoryGuest>? onOpenGuest;

  @override
  State<CachedGuestsPanel> createState() => _CachedGuestsPanelState();
}

class _CachedGuestsPanelState extends State<CachedGuestsPanel> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  _CachedGuestFilter _filter = _CachedGuestFilter.all;
  late List<_CachedGuestRow> _rows;

  @override
  void initState() {
    super.initState();
    _indexSnapshot();
  }

  @override
  void didUpdateWidget(covariant CachedGuestsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.snapshot, widget.snapshot)) _indexSnapshot();
  }

  void _indexSnapshot() {
    _rows =
        [
          for (final guest in widget.snapshot.guests)
            (
              guest: guest,
              name: guest.name.toLowerCase(),
              node: guest.node.toLowerCase(),
              vmid: guest.vmid.toString(),
            ),
        ]..sort((a, b) {
          final byName = a.name.compareTo(b.name);
          if (byName != 0) return byName;
          final byVmid = a.guest.vmid.compareTo(b.guest.vmid);
          return byVmid != 0 ? byVmid : a.guest.node.compareTo(b.guest.node);
        });
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _change(VoidCallback update) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(update);
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final refined = query.isNotEmpty || _filter != _CachedGuestFilter.all;
    final visible = !refined
        ? _rows
        : _rows.where((row) {
            if (!_filter.includes(row.guest)) return false;
            return query.isEmpty ||
                row.name.contains(query) ||
                row.node.contains(query) ||
                row.vmid.contains(query) ||
                row.guest.kind.contains(query);
          }).toList();
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: CustomScrollView(
        key: const Key('cached-guests-list'),
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MessageCard(
                    key: const Key('offline-inventory-banner'),
                    title: 'Cached inventory • not live',
                    icon: Icons.history_rounded,
                    text:
                        'Last observed ${formatAge(widget.snapshot.fetchedAt)}. '
                        'Metrics, configuration and actions require a fresh connection.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('offline-inventory-search'),
                    controller: _search,
                    autocorrect: false,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => _change(() {}),
                    decoration: InputDecoration(
                      labelText: 'Search cached guests',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear cached guest search',
                              onPressed: () => _change(_search.clear),
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    key: const Key('cached-guest-type-filters'),
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final filter in _CachedGuestFilter.values)
                        ChoiceChip(
                          label: Text(filter.label),
                          selected: _filter == filter,
                          onSelected: (_) {
                            FocusScope.of(context).unfocus();
                            _change(() => _filter = filter);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SectionHeading(
                    title: 'Cached entries',
                    trailing: '${visible.length} OF ${_rows.length} SHOWN',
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
                  icon: Icons.search_off_rounded,
                  title: _rows.isEmpty
                      ? 'No cached entries'
                      : 'No matching cached entries',
                  body: _rows.isEmpty
                      ? 'This snapshot contains no saved guest identities.'
                      : 'Search by name, VMID or node, or choose a different type.',
                  action: refined
                      ? TextButton(
                          onPressed: () => _change(() {
                            _search.clear();
                            _filter = _CachedGuestFilter.all;
                          }),
                          child: const Text('Reset cached filters'),
                        )
                      : null,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: CachedGuestTile(
                    guest: visible[index].guest,
                    onTap: widget.onOpenGuest == null
                        ? null
                        : () => widget.onOpenGuest!(visible[index].guest),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class CachedGuestTile extends StatelessWidget {
  const CachedGuestTile({super.key, required this.guest, this.onTap});

  final OfflineInventoryGuest guest;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
    key: ValueKey('offline-guest-${guest.kind}-${guest.vmid}'),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      title: Text(guest.name),
      onTap: onTap,
      trailing: onTap == null ? null : const Icon(Icons.chevron_right_rounded),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'CACHED / NOT LIVE • '
            '${guest.isTemplate ? 'TEMPLATE • ' : ''}'
            '${guest.kind.toUpperCase()} • ${guest.vmid} • ${guest.node}',
          ),
          const SizedBox(height: 6),
          StatusChip(status: guest.status, lastObserved: true),
          const Text('Live actions unavailable.'),
        ],
      ),
    ),
  );
}
