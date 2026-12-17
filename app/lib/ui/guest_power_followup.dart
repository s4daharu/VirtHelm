import 'package:flutter/material.dart';

import '../core/models.dart';

/// A worker reference from the originating submission, never a match by
/// guest name, timestamp, or a similar task from the cluster feed.
enum GuestPowerWorkerClue { referenceReturned, unconfirmed }

/// Keep the original identity in the owning route, not in task or app state.
/// A VMID hold alone does not attribute an operation. A changed name could
/// be a rename or a replacement; neither lets this route rebind the attempt.
final class GuestPowerFollowupTarget {
  GuestPowerFollowupTarget.fromGuest(Guest guest)
    : _node = guest.node,
      _kind = guest.kind,
      _vmid = guest.vmid,
      _originalName = guest.name;

  final String _node;
  final String _kind;
  final int _vmid;
  final String _originalName;

  bool hasOneOnlineNode(Inventory? inventory) {
    if (inventory == null || !Node.isExactTargetName(_node)) return false;
    // Count malformed near-duplicates too, but never accept one as the node.
    final nodes = inventory.nodes.where((n) => n.name.trim() == _node).take(2);
    if (nodes.length != 1) return false;
    final node = nodes.single;
    return node.name == _node && node.status == 'online';
  }

  Guest? resolve(Inventory? inventory) {
    if (inventory == null ||
        inventory.malformedGuestRecords != 0 ||
        !Node.isExactTargetName(_node) ||
        (_kind != 'qemu' && _kind != 'lxc') ||
        _vmid < 1) {
      return null;
    }
    Guest? result;
    for (final guest in inventory.guests) {
      if (guest.vmid != _vmid) continue;
      if (result != null ||
          guest.node != _node ||
          guest.kind != _kind ||
          guest.name != _originalName ||
          guest.isTemplate) {
        return null;
      }
      result = guest;
    }
    return result;
  }
}

/// Local evidence only. This widget has no controller, gateway or actions.
class GuestPowerFollowupPanel extends StatelessWidget {
  const GuestPowerFollowupPanel({
    super.key,
    required this.action,
    required this.worker,
    required this.guest,
    required this.inventoryCurrent,
  });

  final GuestAction action;
  final GuestPowerWorkerClue worker;
  final Guest guest;
  final bool inventoryCurrent;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    final status = !inventoryCurrent
        ? null
        : guest.isRunning
        ? 'Running'
        : guest.isStopped
        ? 'Stopped'
        : null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${action.label}: outcome unconfirmed',
              style: style.titleMedium,
            ),
            const SizedBox(height: 12),
            Text('Worker task', style: style.titleSmall),
            Text(
              worker == GuestPowerWorkerClue.referenceReturned
                  ? 'A task reference was returned. Check its result in Tasks. A worker result is separate from the guest state.'
                  : 'No task reference was confirmed. Check Proxmox task history for the original node, VMID and action. A missing task does not mean the request failed.',
            ),
            const SizedBox(height: 10),
            Text('Guest state', style: style.titleSmall),
            Text(
              status == null
                  ? 'No current running or stopped state is confirmed by this inventory.'
                  : 'Inventory reports $status. That state does not establish what caused it.',
            ),
            const SizedBox(height: 10),
            const Text(
              'Use Refresh to check the guest again. Do not repeat the power request while its outcome is unknown.',
            ),
          ],
        ),
      ),
    );
  }
}
