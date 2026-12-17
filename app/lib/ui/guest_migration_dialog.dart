import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'operation_review_dialog.dart';

/// One check for one selected destination. The guest route observes controller
/// changes and discards this dialog when the connection or guest disappears.
class GuestMigrationDialog extends StatefulWidget {
  const GuestMigrationDialog({
    super.key,
    required this.controller,
    required this.scope,
    required this.blockedReason,
    required this.connection,
  });

  final AppController controller;
  final GuestMigrationScope scope;
  final String? Function() blockedReason;
  final Widget connection;

  @override
  State<GuestMigrationDialog> createState() => _GuestMigrationDialogState();
}

class _GuestMigrationDialogState extends State<GuestMigrationDialog> {
  Future<GuestMigrationPreflight?>? _check;
  String? _expiration;
  String _confirmation = '';

  Guest get _source => widget.scope.source.guest;
  bool get _matches => _confirmation.trim() == _source.vmid.toString();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive && !route.isCurrent) {
      _expiration = 'You left the review. Choose a destination again.';
    }
    _expiration ??= widget.blockedReason();
    if (_expiration != null) return;
    _check ??= widget.controller.inspectGuestMigration(
      widget.scope,
      isOpen: () => mounted && route?.isCurrent == true && _expiration == null,
    );
  }

  void _confirm() {
    if (!mounted || !_matches || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final reason = _expiration ?? widget.blockedReason();
    if (reason != null) {
      setState(() => _expiration = reason);
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final expired = _expiration ??= widget.blockedReason();
    if (expired != null) return OperationReviewExpired(reason: expired);
    return FutureBuilder(
      future: _check,
      builder: (context, snapshot) {
        final source = _source;
        final target = widget.scope.targetNode;
        final check = snapshot.data;
        final checking = snapshot.connectionState != ConnectionState.done;
        final blocker = check?.blocker(source, target);
        final ready = !checking && check != null && blocker == null;
        final title = checking
            ? 'Checking migration…'
            : ready
            ? 'Migrate guest?'
            : blocker != null
            ? 'Migration blocked'
            : 'Checks unavailable';
        final impact = switch ((source.kind, source.isRunning)) {
          ('lxc', true) => 'Downtime is expected during restart migration.',
          ('qemu', true) => 'Requests live migration on shared storage.',
          _ => 'Requests offline migration of this stopped guest.',
        };
        return OperationReviewDialog(
          title: title,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            if (ready)
              FilledButton(
                key: const Key('guest-migration-submit'),
                onPressed: _matches ? _confirm : null,
                child: const Text('Migrate'),
              ),
          ],
          children: [
            Text(
              '${source.kind.toUpperCase()} ${source.vmid} • ${source.name}\n'
              '${source.node} → $target',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            if (ready) ...[
              Text(impact),
              const SizedBox(height: 12),
            ] else ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  checking
                      ? 'Checking permission and destination. Nothing has been submitted.'
                      : blocker ??
                            (snapshot.error is PveFailure &&
                                    (snapshot.error as PveFailure).status == 403
                                ? 'Could not verify VM.Migrate for this guest and destination.'
                                : 'Cannot verify migration. Refresh and try again.'),
                ),
              ),
              const SizedBox(height: 12),
            ],
            widget.connection,
            if (ready) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  'VM.Migrate reported. Proxmox lists $target as allowed '
                  'and reports this guest as ${check.running ? 'running' : 'stopped'}.',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                source.kind == 'qemu'
                    ? 'No local disks or local host resources reported.'
                    : 'Proxmox determines storage transfer. Storage remapping and force options are not available.',
              ),
              if (source.isRunning && source.kind == 'lxc')
                const Text(
                  'The container stops, moves and starts on the destination.',
                ),
              const SizedBox(height: 12),
              const Text(
                'These checks do not guarantee a successful move. '
                'VirtHelm checks again before submitting once. It never retries automatically.',
              ),
              const SizedBox(height: 16),
              Text(
                'Type VMID ${source.vmid} to confirm.',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('guest-migration-confirmation'),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'VMID confirmation',
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => _confirmation = value),
              ),
            ],
          ],
        );
      },
    );
  }
}
