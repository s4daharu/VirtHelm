import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'components.dart';
import 'provisioning_confirmation_dialog.dart';
import 'provisioning_workspace.dart';

class TemplateClonePage extends StatefulWidget {
  const TemplateClonePage({
    super.key,
    required this.controller,
    required this.source,
    required this.profileId,
    required this.generation,
  });

  final AppController controller;
  final Guest source;
  final String profileId;
  final int generation;

  @override
  State<TemplateClonePage> createState() => _TemplateClonePageState();
}

class _TemplateClonePageState extends State<TemplateClonePage> {
  late final TextEditingController _vmidController;
  late final TextEditingController _nameController;
  bool _loadingSuggestion = true;
  bool _submitting = false;
  String? _suggestionError;

  bool get _currentSession =>
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  Guest? get _currentSource {
    if (!_currentSession) return null;
    final inventory = widget.controller.inventory;
    if (inventory == null) return null;
    final matches = inventory.guests
        .where((guest) => guest.vmid == widget.source.vmid)
        .take(2);
    if (matches.length != 1) return null;
    final guest = matches.single;
    return guest.node == widget.source.node &&
            guest.kind == widget.source.kind &&
            guest.name == widget.source.name &&
            guest.isTemplate
        ? guest
        : null;
  }

  @override
  void initState() {
    super.initState();
    _vmidController = TextEditingController();
    var baseName = widget.source.name
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-');
    while (baseName.startsWith('-')) {
      baseName = baseName.substring(1);
    }
    while (baseName.endsWith('-')) {
      baseName = baseName.substring(0, baseName.length - 1);
    }
    if (baseName.isEmpty) baseName = 'template';
    if (baseName.length > 58) baseName = baseName.substring(0, 58);
    while (baseName.endsWith('-')) {
      baseName = baseName.substring(0, baseName.length - 1);
    }
    _nameController = TextEditingController(text: '$baseName-copy');
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSuggestedVmid());
  }

  @override
  void dispose() {
    _vmidController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestedVmid() async {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    final source = _currentSource;
    if (source == null || route?.isCurrent != true) {
      if (mounted) setState(() => _loadingSuggestion = false);
      return;
    }
    bool stillVisible() =>
        mounted &&
        _currentSession &&
        route?.isCurrent == true &&
        identical(_currentSource, source);
    try {
      final vmid = await widget.controller.suggestTemplateCloneVmid(
        profileId: widget.profileId,
        generation: widget.generation,
        source: source,
      );
      if (!stillVisible()) return;
      setState(() {
        _loadingSuggestion = false;
        if (vmid != null && _vmidController.text.trim().isEmpty) {
          _vmidController.text = vmid.toString();
        } else if (vmid == null) {
          _suggestionError =
              'Could not confirm a suggested VMID. Enter an unused VMID manually.';
        }
      });
    } on PveFailure catch (error) {
      if (!stillVisible()) return;
      setState(() {
        _loadingSuggestion = false;
        _suggestionError = error.message;
      });
    } catch (_) {
      if (!stillVisible()) return;
      setState(() {
        _loadingSuggestion = false;
        _suggestionError =
            'Could not load a suggested VMID. Enter an unused VMID manually.';
      });
    } finally {
      if (mounted && _currentSession && _loadingSuggestion) {
        setState(() => _loadingSuggestion = false);
      }
    }
  }

  GuestCloneRequest? _request() {
    final vmid = int.tryParse(_vmidController.text.trim());
    if (vmid == null) return null;
    return GuestCloneRequest(newVmid: vmid, name: _nameController.text);
  }

  String? _validationError() {
    final request = _request();
    if (request == null) return 'Enter a numeric VMID.';
    return request.validationError;
  }

  Future<bool> _confirm(Guest source, GuestCloneRequest request) async {
    FocusScope.of(context).unfocus();
    GuestCloneReviewScope? currentScope() =>
        widget.controller.guestCloneReviewScope(
          profileId: widget.profileId,
          generation: widget.generation,
          source: source,
          request: request,
        );
    final reviewed = currentScope();
    bool canSubmit() {
      final current = _request()?.normalized();
      return reviewed != null &&
          currentScope() == reviewed &&
          current?.newVmid == request.newVmid &&
          current?.name == request.name &&
          !widget.controller.isGuestActionBlocked(source) &&
          !widget.controller.isProvisioningTargetBlocked(
            source.kind,
            source.node,
            request.newVmid,
          );
    }

    final confirmed =
        await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ProvisioningConfirmationDialog(
            controller: widget.controller,
            isCurrent: () =>
                mounted && _currentSession && _currentSource != null,
            canSubmit: canSubmit,
            loadReadiness: (isOpen) => reviewed == null
                ? Future<GuestCreateReadiness?>.value()
                : widget.controller.inspectGuestCloneReadiness(
                    reviewed,
                    isOpen: () => isOpen() && canSubmit(),
                  ),
            readinessSummary:
                'VM.Clone on the source and VM.Allocate on the destination were reported. '
                'Proxmox reported the VMID available; it is not reserved.',
            vmid: request.newVmid,
            title: 'Confirm full template clone',
            keyPrefix: 'clone',
            submitLabel: 'Clone',
            target:
                'Destination: ${request.name.trim()} '
                '(VMID ${request.newVmid})\nNode: ${source.node}',
            impact: 'Full clone uses storage.',
            details: [
              Text(
                'Source: ${source.name} (${source.kind.toUpperCase()} ${source.vmid}) '
                'on ${source.node}\n\n'
                'VirtHelm will request one full clone on the same node. '
                'Proxmox will choose the destination storage using its '
                'default clone behavior.',
              ),
              const SizedBox(height: 12),
              const Text(
                'These checks do not verify storage capacity or network and '
                'datastore permissions. Proxmox makes the final decision.',
              ),
            ],
          ),
        ) ??
        false;
    return confirmed && mounted && _currentSession && canSubmit();
  }

  Future<void> _reviewAndSubmit() async {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    bool stillVisible() =>
        mounted && _currentSession && route?.isCurrent == true;
    if (_submitting || !stillVisible()) return;
    final source = _currentSource;
    if (source == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Template is no longer current. Refresh and reopen it.',
          ),
        ),
      );
      return;
    }
    final error = _validationError();
    final request = _request();
    if (error != null || request == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error ?? 'Invalid clone request.')),
      );
      return;
    }
    final draft = request.normalized();
    bool currentApproval() {
      if (!stillVisible()) return false;
      final latest = _request()?.normalized();
      return latest?.newVmid == draft.newVmid && latest?.name == draft.name;
    }

    final confirmed = await _confirm(source, draft);
    if (!confirmed || !currentApproval()) return;

    setState(() => _submitting = true);
    try {
      await widget.controller.runTemplateClone(
        source,
        draft,
        profileId: widget.profileId,
        isOpen: currentApproval,
      );
      if (!mounted || !stillVisible()) return;
      Navigator.pop(context, true);
    } on PveFailure catch (error) {
      if (!mounted || !stillVisible()) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted || !stillVisible()) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not submit template clone.')),
      );
    } finally {
      if (mounted && _currentSession) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      if (!_currentSession || _currentSource == null) {
        return Scaffold(
          appBar: AppBar(title: const Text('Clone unavailable')),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Connection or template inventory changed. Reopen the template '
                'from the active connection.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        );
      }

      final source = _currentSource!;
      final blocked = widget.controller.isGuestActionBlocked(source);
      final validation = _validationError();
      final canReview =
          !_submitting &&
          !blocked &&
          !widget.controller.refreshing &&
          widget.controller.isInventoryWriteSafe &&
          validation == null;
      return ProvisioningWorkspace(
        title: 'Clone template',
        listKey: const Key('clone-create-list'),
        hint: _submitting
            ? null
            : blocked
            ? 'A task is pending or its outcome is uncertain. Check Tasks.'
            : widget.controller.refreshing
            ? 'Wait for inventory refresh.'
            : !widget.controller.isInventoryWriteSafe
            ? 'Refresh live inventory before reviewing.'
            : validation,
        action: FilledButton.icon(
          key: const Key('clone-review-submit'),
          onPressed: canReview ? _reviewAndSubmit : null,
          icon: _submitting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.fact_check_outlined),
          label: Text(_submitting ? 'Submitting…' : 'Review and clone'),
        ),
        form: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.copy_all_rounded),
              title: Text(source.name),
              subtitle: Text(
                '${source.kind.toUpperCase()} template • VMID ${source.vmid} • '
                '${source.node}',
              ),
            ),
          ),
          const SizedBox(height: 12),
          const SectionHeading(title: 'Full same-node clone'),
          const SizedBox(height: 6),
          const Text(
            'Creates a full clone on the same node. Proxmox chooses storage. '
            'Linked clones and cross-node clones are not available here.',
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('clone-vmid-field'),
            controller: _vmidController,
            enabled: !_submitting,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: 'Destination VMID',
              helperMaxLines: 3,
              helperText: _loadingSuggestion
                  ? 'Checking the next free VMID…'
                  : '100–999999999',
              suffixIcon: _loadingSuggestion
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : null,
            ),
          ),
          if (_suggestionError != null) ...[
            const SizedBox(height: 8),
            Text(
              _suggestionError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            key: const Key('clone-name-field'),
            controller: _nameController,
            enabled: !_submitting,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (canReview) _reviewAndSubmit();
            },
            decoration: InputDecoration(
              labelText: source.kind == 'lxc' ? 'Hostname' : 'Name',
              helperMaxLines: 3,
              helperText:
                  '1–63 letters, numbers, or hyphens; no leading/trailing hyphen',
            ),
          ),
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Safety preflight',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '• Fresh clean inventory and exact template identity\n'
                    '• Destination VMID absent locally and free on the server\n'
                    '• VM.Clone on the source template\n'
                    '• VM.Allocate on the destination VMID\n'
                    '• Exactly one clone POST; ambiguous outcomes are locked',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Datastore.AllocateSpace and SDN.Use can also be required '
                    'by Proxmox depending on the template. This initial wizard '
                    'does not claim those checks; a server denial is shown '
                    'without retrying the write.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}
