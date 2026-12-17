import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'operation_review_dialog.dart';

/// Shows exact-guest read evidence before exposing the snapshot create action.
class GuestSnapshotCreateDialog extends StatefulWidget {
  const GuestSnapshotCreateDialog({
    super.key,
    required this.controller,
    required this.scope,
    required this.blockedReason,
    required this.connection,
  });

  final AppController controller;
  final GuestSnapshotScope scope;
  final String? Function() blockedReason;
  final Widget connection;

  @override
  State<GuestSnapshotCreateDialog> createState() =>
      _GuestSnapshotCreateDialogState();
}

class _GuestSnapshotCreateDialogState extends State<GuestSnapshotCreateDialog> {
  Future<GuestSnapshotCreateReadiness?>? _readiness;
  String? _expiration;
  String _name = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive && !route.isCurrent) {
      _expiration = 'You left this review. Reopen it to check snapshots again.';
    }
    _expiration ??= widget.blockedReason();
    if (_expiration != null) return;
    _readiness ??= widget.controller.inspectGuestSnapshotCreateReadiness(
      widget.scope,
      isOpen: () =>
          mounted &&
          route?.isCurrent == true &&
          _expiration == null &&
          widget.blockedReason() == null,
    );
  }

  String? _nameError(GuestSnapshotCreateReadiness? report) =>
      GuestSnapshotCreateRequest(
        name: _name,
      ).validationErrorFor(widget.scope.guest.kind) ??
      report?.nameConflict(_name);

  void _confirm(GuestSnapshotCreateReadiness report) {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        report.blocker != null ||
        _nameError(report) != null) {
      return;
    }
    final reason = _expiration ?? widget.blockedReason();
    if (reason != null) {
      setState(() => _expiration = reason);
      return;
    }
    Navigator.pop(context, _name.trim());
  }

  @override
  Widget build(BuildContext context) {
    final expired = _expiration ??= widget.blockedReason();
    if (expired != null) return OperationReviewExpired(reason: expired);

    return FutureBuilder<GuestSnapshotCreateReadiness?>(
      future: _readiness,
      builder: (context, snapshot) {
        final guest = widget.scope.guest;
        final report = snapshot.data;
        final checking = snapshot.connectionState != ConnectionState.done;
        final canName = !checking && report != null && report.blocker == null;
        return OperationReviewDialog(
          title: checking
              ? 'Checking snapshot readiness…'
              : 'Snapshot ${guest.name}?',
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            if (canName)
              FilledButton(
                key: const Key('guest-snapshot-create-submit'),
                onPressed: _nameError(report) == null
                    ? () => _confirm(report)
                    : null,
                child: const Text('Create snapshot'),
              ),
          ],
          children: [
            Text(
              '${guest.node} • ${guest.kind.toUpperCase()} • VMID ${guest.vmid}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 10),
            const Text(
              'Snapshots are not backups. Proxmox determines which guest disks and settings can be captured.',
            ),
            if (guest.kind == 'qemu')
              const Text('VirtHelm does not request RAM capture.'),
            const SizedBox(height: 12),
            widget.connection,
            Semantics(
              liveRegion: true,
              child: Text(
                checking
                    ? 'Checking permission and the current snapshot list.'
                    : report?.blocker ??
                          (canName
                              ? 'VM.Snapshot reported. The name is checked against the visible list. VirtHelm rechecks before submitting once.'
                              : 'Could not check readiness. Refresh the guest and try again.'),
              ),
            ),
            if (canName) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('guest-snapshot-name'),
                maxLength: 40,
                decoration: InputDecoration(
                  labelText: 'Snapshot name',
                  hintText: 'before-upgrade',
                  border: const OutlineInputBorder(),
                  errorText: _name.trim().isEmpty ? null : _nameError(report),
                  helperText: '2–40 characters. Start with a letter.',
                  errorMaxLines: 3,
                  helperMaxLines: 2,
                ),
                onChanged: (value) => setState(() => _name = value),
              ),
            ],
          ],
        );
      },
    );
  }
}
