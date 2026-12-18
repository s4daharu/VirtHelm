import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/guest_list_filter.dart';
import '../core/models.dart';
import 'components.dart';
import 'node_brief.dart';
import 'guest_page.dart';

class NodeWorkloadsPage extends StatefulWidget {
  const NodeWorkloadsPage({
    super.key,
    required this.controller,
    required this.profileId,
    required this.generation,
    required this.node,
  });

  final AppController controller;
  final String profileId;
  final int generation;
  final String node;

  @override
  State<NodeWorkloadsPage> createState() => _NodeWorkloadsPageState();
}

class _NodeWorkloadsPageState extends State<NodeWorkloadsPage> {
  Inventory? _indexed;
  GuestListIndex? _index;
  int _total = 0;
  String _query = '';
  GuestKindFilter _kind = GuestKindFilter.all;

  NodeObservationScope? get _current => widget.controller.nodeWorkloadScope(
    profileId: widget.profileId,
    generation: widget.generation,
    node: widget.node,
  );

  void _open(NodeObservationScope scope, Guest guest) {
    if (!mounted || _current != scope) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GuestPage(
          controller: widget.controller,
          profileId: widget.profileId,
          generation: widget.generation,
          guest: guest,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => NodeBriefScaffold(
    appBar: AppBar(title: const Text('Node workloads')),
    body: AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final current = _current;
        final inventory = current?.observation;
        if (!identical(inventory, _indexed)) {
          _indexed = inventory;
          _index = null;
          _total = 0;
          if (inventory != null) {
            final workloads = inventory.guests
                .where(
                  (guest) => guest.node == widget.node && !guest.isTemplate,
                )
                .toList(growable: false);
            _total = workloads.length;
            _index = GuestListIndex(workloads, isFavorite: (_) => false);
          }
        }
        if (current == null) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: MessageCard(
              text:
                  'Current node inventory is unavailable. Refresh from the node overview.',
              tone: MessageTone.warning,
            ),
          );
        }
        final rows = _index!.visible(
          sort: GuestSort.name,
          search: _query,
          kind: _kind,
        );
        return SafeArea(
          child: CustomScrollView(
            key: const Key('node-workloads-list'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NodeBriefLeafMasthead(name: widget.node),
                      Text('$_total visible workloads'),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const Key('node-workloads-search'),
                        initialValue: _query,
                        onChanged: (value) => setState(() => _query = value),
                        autocorrect: false,
                        enableSuggestions: false,
                        enableIMEPersonalizedLearning: false,
                        decoration: const InputDecoration(
                          labelText: 'Search workloads',
                          prefixIcon: Icon(Icons.search_rounded),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final (kind, label) in [
                            (GuestKindFilter.all, 'All'),
                            (GuestKindFilter.qemu, 'VMs'),
                            (GuestKindFilter.lxc, 'Containers'),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: _kind == kind,
                              onSelected: (_) => setState(() => _kind = kind),
                            ),
                        ],
                      ),
                      if (rows.isEmpty)
                        MessageCard(
                          text: _total == 0
                              ? 'No workloads were visible on this node.'
                              : 'No workloads match your filters.',
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final guest = rows[index];
                    return NodeBriefRow(
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        title: Text(guest.name),
                        subtitle: Text(
                          '${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid}'
                          ' · Reported ${guest.status}',
                        ),
                        onTap: () => _open(current, guest),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
