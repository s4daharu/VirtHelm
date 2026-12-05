import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/offline_inventory.dart';
import 'components.dart';
import 'theme.dart';

/// A details route can only show the specific saved snapshot that opened it.
class CachedDetailsScope {
  const CachedDetailsScope({
    required this.controller,
    required this.profileId,
    required this.generation,
    required this.snapshot,
  });

  final AppController controller;
  final String profileId;
  final int generation;
  final OfflineInventorySnapshot snapshot;

  DateTime get expiresAt =>
      snapshot.fetchedAt.add(OfflineInventorySnapshot.maxAge);

  bool get isCurrent {
    final now = DateTime.now();
    return controller.offlineInventoryEnabled &&
        controller.active?.id == profileId &&
        controller.connectionGeneration == generation &&
        controller.inventory == null &&
        identical(controller.cachedInventory, snapshot) &&
        !now.isBefore(snapshot.fetchedAt) &&
        now.isBefore(expiresAt);
  }

  void openGuest(BuildContext context, OfflineInventoryGuest guest) {
    if (!isCurrent || !snapshot.guests.contains(guest)) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CachedResourceDetails(scope: this, guest: guest),
      ),
    );
  }

  void openNode(BuildContext context, OfflineInventoryNode node) {
    if (!isCurrent || !snapshot.nodes.contains(node)) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CachedResourceDetails(scope: this, node: node),
      ),
    );
  }
}

class CachedResourceDetails extends StatefulWidget {
  const CachedResourceDetails({
    super.key,
    required this.scope,
    this.node,
    this.guest,
  }) : assert((node == null) != (guest == null));

  final CachedDetailsScope scope;
  final OfflineInventoryNode? node;
  final OfflineInventoryGuest? guest;

  @override
  State<CachedResourceDetails> createState() => _CachedResourceDetailsState();
}

class _CachedResourceDetailsState extends State<CachedResourceDetails> {
  Timer? _expiry;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    final remaining = widget.scope.expiresAt.difference(DateTime.now());
    if (remaining > Duration.zero) {
      _expiry = Timer(remaining, () {
        if (mounted) setState(() => _expired = true);
      });
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.scope.controller,
    builder: (context, _) {
      final scope = widget.scope;
      _expired = _expired || !scope.isCurrent;
      return Scaffold(
        appBar: AppBar(title: const Text('Cached details')),
        body: _expired
            ? const SafeArea(
                child: EmptyState(
                  icon: Icons.history_rounded,
                  title: 'Cached details unavailable',
                  body:
                      'The saved snapshot expired or changed. Go back to the current inventory.',
                ),
              )
            : SafeArea(
                child: ListView(
                  key: const Key('cached-resource-details'),
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                  children: [
                    if (widget.guest case final guest?)
                      ..._guestDetails(guest)
                    else if (widget.node case final node?)
                      ..._nodeDetails(node),
                    const SizedBox(height: 10),
                    const MessageCard(
                      text:
                          'Saved inventory only. Metrics, configuration and actions require a live connection.',
                      icon: Icons.history_rounded,
                    ),
                  ],
                ),
              ),
      );
    },
  );

  Widget _identity(String name, String subtitle, String status) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: ResourceIdentity(
        icon: null,
        title: name,
        subtitle:
            '$subtitle\nLast observed ${formatAge(widget.scope.snapshot.fetchedAt)}',
        status: StatusChip(status: status, lastObserved: true),
      ),
    ),
  );

  List<Widget> _guestDetails(OfflineInventoryGuest guest) {
    final node = widget.scope.snapshot.nodes
        .where((node) => node.name == guest.node)
        .firstOrNull;
    return [
      _identity(
        guest.name,
        '${guest.kind.toUpperCase()} • VMID ${guest.vmid}'
        '${guest.isTemplate ? ' • Template' : ''}',
        guest.status,
      ),
      const SizedBox(height: 8),
      MessageCard(
        title: 'Node: ${guest.node}',
        text: node == null
            ? 'No saved node status in this snapshot.'
            : 'Last observed node status: ${node.status}.',
        icon: Icons.dns_outlined,
      ),
    ];
  }

  List<Widget> _nodeDetails(OfflineInventoryNode node) {
    var vms = 0, containers = 0, templates = 0;
    for (final guest in widget.scope.snapshot.guests) {
      if (guest.node != node.name) continue;
      if (guest.isTemplate) {
        templates++;
      } else if (guest.kind == 'qemu') {
        vms++;
      } else {
        containers++;
      }
    }
    return [
      _identity(node.name, 'Node', node.status),
      const SizedBox(height: 8),
      MessageCard(
        title: 'Guests in this saved snapshot',
        text: 'VMs: $vms\nContainers: $containers\nTemplates: $templates',
        icon: Icons.inventory_2_outlined,
      ),
    ];
  }
}
