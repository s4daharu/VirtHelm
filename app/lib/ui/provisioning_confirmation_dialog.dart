import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import 'operation_review_dialog.dart';

/// Owns its text controller until the dialog route is actually disposed.
class ProvisioningConfirmationDialog extends StatefulWidget {
  const ProvisioningConfirmationDialog({
    super.key,
    required this.controller,
    required this.isCurrent,
    required this.canSubmit,
    required this.vmid,
    required this.title,
    required this.target,
    required this.impact,
    required this.details,
    required this.keyPrefix,
    required this.submitLabel,
  });

  final AppController controller;
  final bool Function() isCurrent;
  final bool Function() canSubmit;
  final int vmid;
  final String title;
  final String target;
  final String impact;
  final List<Widget> details;
  final String keyPrefix;
  final String submitLabel;

  @override
  State<ProvisioningConfirmationDialog> createState() =>
      _ProvisioningConfirmationDialogState();
}

class _ProvisioningConfirmationDialogState
    extends State<ProvisioningConfirmationDialog> {
  final _typedController = TextEditingController();
  bool _expired = false;

  @override
  void dispose() {
    _typedController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      if (!widget.isCurrent()) {
        _expired = true;
        return const OperationReviewExpired(
          reason:
              'Connection or source changed. Reopen the provisioning workflow.',
          dismissLabel: 'Close',
        );
      }
      if (_expired || !widget.canSubmit()) {
        _expired = true;
        return const OperationReviewExpired(
          reason:
              'Live inventory or target availability changed. '
              'Cancel and refresh before reviewing again.',
        );
      }
      final matches = _typedController.text.trim() == widget.vmid.toString();
      return OperationReviewDialog(
        title: widget.title,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: Key('${widget.keyPrefix}-confirm-submit'),
            onPressed: matches
                ? () {
                    if (_expired || ModalRoute.of(context)?.isCurrent != true) {
                      return;
                    }
                    if (widget.isCurrent() && widget.canSubmit()) {
                      Navigator.pop(context, true);
                    } else {
                      setState(() => _expired = true);
                    }
                  }
                : null,
            child: Text(widget.submitLabel),
          ),
        ],
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.target,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(widget.impact),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Connection: ${widget.controller.active?.name ?? 'Unknown'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (widget.controller.active?.allowInvalidCertificates == true) ...[
            const SizedBox(height: 12),
            Text(
              'INSECURE: server certificate verification is disabled '
              'for this connection.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 12),
          ...widget.details,
          const SizedBox(height: 16),
          Text(
            'Type VMID ${widget.vmid} to submit:',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          TextField(
            key: Key('${widget.keyPrefix}-confirm-vmid'),
            controller: _typedController,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Confirm destination VMID',
            ),
          ),
        ],
      );
    },
  );
}
