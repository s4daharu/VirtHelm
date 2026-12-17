import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'operation_review_dialog.dart';

enum GuestSnapshotAction { rollback, delete }

/// Owns its confirmation field until the dialog route is disposed.
///
/// The caller supplies live session and safety checks so a reconnect, guest
/// disappearance or pending mutation expires the confirmation immediately.
class GuestSnapshotActionDialog extends StatefulWidget {
  const GuestSnapshotActionDialog({
    super.key,
    required this.controller,
    required this.isCurrent,
    required this.blockedReason,
    required this.guest,
    required this.snapshot,
    required this.action,
  });

  final AppController controller;
  final bool Function() isCurrent;
  final String? Function() blockedReason;
  final Guest guest;
  final GuestSnapshot snapshot;
  final GuestSnapshotAction action;

  @override
  State<GuestSnapshotActionDialog> createState() =>
      _GuestSnapshotActionDialogState();
}

class _GuestSnapshotActionDialogState extends State<GuestSnapshotActionDialog> {
  final _confirmationController = TextEditingController();
  String? _expiration;

  bool get _matchesSnapshot =>
      _confirmationController.text.trim() == widget.snapshot.name;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive && !route.isCurrent) {
      _expiration ??= 'You left this review. Reopen snapshot actions.';
    }
  }

  void _approve() {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        _expiration != null ||
        !_matchesSnapshot) {
      return;
    }
    if (!widget.isCurrent()) {
      setState(() {});
      return;
    }
    final reason = widget.blockedReason();
    if (reason != null) {
      setState(() => _expiration = reason);
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  void dispose() {
    _confirmationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rollback = widget.action == GuestSnapshotAction.rollback;
    final prefix = rollback ? 'snapshot-rollback' : 'snapshot-delete';
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        if (!widget.isCurrent()) {
          return const OperationReviewExpired(
            reason:
                'Connection or guest changed. Reopen the guest from the active '
                'connection before acting on a snapshot.',
            dismissLabel: 'Close',
          );
        }

        final expiration = _expiration ??= widget.blockedReason();
        if (expiration != null) {
          return OperationReviewExpired(reason: expiration);
        }
        final scheme = Theme.of(context).colorScheme;
        return OperationReviewDialog(
          key: Key('$prefix-dialog'),
          title: rollback ? 'Rollback?' : 'Delete snapshot?',
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: Key('$prefix-submit'),
              onPressed: _matchesSnapshot ? _approve : null,
              child: Text(rollback ? 'Roll back' : 'Delete'),
            ),
          ],
          children: [
            Text(
              'Snapshot: ${widget.snapshot.name}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            Text(
              rollback ? 'Changes will be lost.' : 'Deletion is permanent.',
              style: TextStyle(
                color: scheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${widget.guest.kind.toUpperCase()} ${widget.guest.vmid} '
              '• ${widget.guest.node} • ${widget.guest.name}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            Text(
              'Connection: ${widget.controller.active?.name ?? 'Unknown'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (widget.controller.active?.allowInvalidCertificates == true) ...[
              const SizedBox(height: 4),
              Text(
                'INSECURE: server certificate verification is disabled '
                'for this connection.',
                style: TextStyle(
                  color: scheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              rollback
                  ? 'The guest must remain stopped and will not start '
                        'automatically. Disk and configuration changes '
                        'after the snapshot will be discarded. Snapshots '
                        'are not backups.'
                  : 'Proxmox may consolidate snapshot data. Deleting a '
                        'snapshot does not roll back the running guest state.',
            ),
            if (widget.snapshot.description != null) ...[
              const SizedBox(height: 6),
              Text(
                'Description: ${widget.snapshot.description!}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 8),
            Text(
              rollback
                  ? 'Immediately before one POST, VirtHelm rechecks the '
                        'exact stopped guest, VM.Snapshot.Rollback and a '
                        'fresh complete snapshot list. The mutation is '
                        'never retried automatically.'
                  : 'Immediately before one DELETE, VirtHelm rechecks the '
                        'exact guest, VM.Snapshot and a fresh complete '
                        'snapshot list. The mutation is never retried '
                        'automatically.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Text(
              'Type ${widget.snapshot.name} to confirm:',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            TextField(
              key: Key('$prefix-confirm-name'),
              controller: _confirmationController,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Snapshot name',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        );
      },
    );
  }
}
