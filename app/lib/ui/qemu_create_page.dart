import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'components.dart';
import 'provisioning_confirmation_dialog.dart';
import 'provisioning_workspace.dart';

class QemuCreatePage extends StatefulWidget {
  const QemuCreatePage({
    super.key,
    required this.controller,
    required this.profileId,
    required this.generation,
  });

  final AppController controller;
  final String profileId;
  final int generation;

  @override
  State<QemuCreatePage> createState() => _QemuCreatePageState();
}

class _QemuCreatePageState extends State<QemuCreatePage> {
  late final TextEditingController _vmidController;
  late final TextEditingController _nameController;
  late final TextEditingController _memoryController;
  String? _node;
  int _cores = 2;
  bool _onBoot = false;
  bool _loadingSuggestion = true;
  bool _submitting = false;
  String? _suggestionError;

  bool get _currentSession =>
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  List<String> get _onlineNodes {
    if (!_currentSession) return const [];
    final values =
        widget.controller.inventory?.nodes
            .where((node) => node.status == 'online')
            .map((node) => node.name)
            .toSet()
            .toList() ??
        <String>[];
    values.sort();
    return values;
  }

  @override
  void initState() {
    super.initState();
    _vmidController = TextEditingController();
    _nameController = TextEditingController();
    _memoryController = TextEditingController(text: '2048');
    final onlineNodes = _onlineNodes;
    _node = onlineNodes.isEmpty ? null : onlineNodes.first;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSuggestedVmid());
  }

  @override
  void dispose() {
    _vmidController.dispose();
    _nameController.dispose();
    _memoryController.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestedVmid() async {
    if (!mounted || !_currentSession) return;
    try {
      final vmid = await widget.controller.suggestQemuCreateVmid(
        profileId: widget.profileId,
        generation: widget.generation,
      );
      if (!mounted || !_currentSession) return;
      setState(() {
        _loadingSuggestion = false;
        if (vmid != null && _vmidController.text.trim().isEmpty) {
          _vmidController.text = vmid.toString();
          if (_nameController.text.trim().isEmpty) {
            _nameController.text = 'vm-$vmid';
          }
        } else if (vmid == null) {
          _suggestionError =
              'Could not confirm a suggested VMID. Enter an unused VMID manually.';
        }
      });
    } on PveFailure catch (error) {
      if (!mounted || !_currentSession) return;
      setState(() {
        _loadingSuggestion = false;
        _suggestionError = error.message;
      });
    } catch (_) {
      if (!mounted || !_currentSession) return;
      setState(() {
        _loadingSuggestion = false;
        _suggestionError =
            'Could not load a suggested VMID. Enter an unused VMID manually.';
      });
    }
  }

  QemuCreateRequest? _request() {
    final node = _node;
    final vmid = int.tryParse(_vmidController.text.trim());
    final memory = int.tryParse(_memoryController.text.trim());
    if (node == null || vmid == null || memory == null) return null;
    return QemuCreateRequest(
      node: node,
      vmid: vmid,
      name: _nameController.text,
      cores: _cores,
      memoryMiB: memory,
      onBoot: _onBoot,
    );
  }

  String? _validationError() {
    final node = _node;
    if (node == null) return 'Select an online destination node.';
    if (int.tryParse(_vmidController.text.trim()) == null) {
      return 'Enter a numeric VMID.';
    }
    if (int.tryParse(_memoryController.text.trim()) == null) {
      return 'Enter memory in MiB.';
    }
    return _request()?.validationError;
  }

  bool _nodeStillOnline(String node) => _onlineNodes.contains(node);

  Future<bool> _confirm(QemuCreateRequest request) async {
    FocusScope.of(context).unfocus();
    GuestCreateReviewScope? currentScope() =>
        widget.controller.guestCreateReviewScope(
          profileId: widget.profileId,
          generation: widget.generation,
          request: request,
        );
    final reviewed = currentScope();
    bool canSubmit() =>
        reviewed != null &&
        currentScope() == reviewed &&
        _request()?.reviewFields == request.reviewFields &&
        !widget.controller.isProvisioningTargetBlocked(
          request.kind,
          request.node,
          request.vmid,
        );
    final confirmed =
        await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ProvisioningConfirmationDialog(
            controller: widget.controller,
            isCurrent: () => mounted && _currentSession,
            canSubmit: canSubmit,
            loadReadiness: (isOpen) => reviewed == null
                ? Future<GuestCreateReadiness?>.value()
                : widget.controller.inspectGuestCreateReadiness(
                    reviewed,
                    isOpen: () => isOpen() && canSubmit(),
                  ),
            checksTemplateStorage: false,
            vmid: request.vmid,
            title: 'Create QEMU VM?',
            keyPrefix: 'qemu-create',
            submitLabel: 'Create VM',
            target:
                'VM: ${request.name.trim()} (VMID ${request.vmid})\n'
                'Node: ${request.node}',
            impact: 'Empty VM, no disk or network.',
            details: [
              Text(
                'CPU: ${request.cores} cores\n'
                'Memory: ${request.memoryMiB} MiB\n'
                'Start at boot: ${request.onBoot ? 'Yes' : 'No'}',
              ),
              const SizedBox(height: 12),
              const Text(
                'This does not allocate a disk, attach a network, mount '
                'installation media, join a pool, enable HA, or start the VM.',
              ),
              const SizedBox(height: 12),
              const Text(
                'Preflight rechecks the online node, clean live '
                'inventory, destination VMID, and VM.Allocate + '
                'VM.Config.CPU/Memory/Options before one create POST.',
              ),
            ],
          ),
        ) ??
        false;
    return confirmed && mounted && _currentSession && canSubmit();
  }

  Future<void> _reviewAndSubmit() async {
    if (_submitting ||
        !_currentSession ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final request = _request();
    final error = _validationError();
    if (request == null || error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error ?? 'Invalid VM create request.')),
      );
      return;
    }
    if (!_nodeStillOnline(request.node)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Destination node is no longer online. Refresh and review again.',
          ),
        ),
      );
      return;
    }
    final confirmed = await _confirm(request.normalized());
    if (!confirmed || !mounted || !_currentSession) return;

    setState(() => _submitting = true);
    try {
      await widget.controller.runQemuCreate(
        request,
        profileId: widget.profileId,
        generation: widget.generation,
      );
      if (!mounted || !_currentSession) return;
      Navigator.pop(context, true);
    } on PveFailure catch (error) {
      if (!mounted || !_currentSession) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted || !_currentSession) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not submit QEMU VM creation.')),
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
      if (!_currentSession) {
        return Scaffold(
          appBar: AppBar(title: const Text('Create VM unavailable')),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Connection changed. Reopen the create flow from Guests.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        );
      }

      final onlineNodes = _onlineNodes;
      final selectedNode = _node;
      final request = _request();
      final blocked =
          request != null &&
          widget.controller.isProvisioningTargetBlocked(
            'qemu',
            request.node,
            request.vmid,
          );
      final validationError = _validationError();
      final canReview =
          !_submitting &&
          !blocked &&
          selectedNode != null &&
          onlineNodes.contains(selectedNode) &&
          !widget.controller.refreshing &&
          widget.controller.isInventoryWriteSafe &&
          validationError == null;

      return ProvisioningWorkspace(
        title: 'Create QEMU VM',
        listKey: const Key('qemu-create-list'),
        hint: _submitting
            ? null
            : blocked
            ? 'This VMID has a pending or uncertain task. Check Tasks.'
            : widget.controller.refreshing
            ? 'Wait for inventory refresh.'
            : !widget.controller.isInventoryWriteSafe
            ? 'Refresh live inventory before reviewing.'
            : !onlineNodes.contains(selectedNode)
            ? 'Select an online destination node.'
            : validationError,
        action: FilledButton.icon(
          key: const Key('qemu-create-review-submit'),
          onPressed: canReview ? _reviewAndSubmit : null,
          icon: _submitting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.fact_check_outlined),
          label: Text(_submitting ? 'Submitting…' : 'Review and create'),
        ),
        form: [
          const WorkspaceIntro(
            icon: Icons.computer_outlined,
            title: 'Empty VM shell',
            description:
                'Create a stopped VM with CPU and memory. '
                'This flow does not attach storage, networking or installation media.',
          ),
          const SizedBox(height: 18),
          const SectionHeading(title: 'Destination'),
          const SizedBox(height: 10),
          DropdownMenu<String>(
            key: const Key('qemu-create-node'),
            initialSelection: selectedNode,
            enabled: !_submitting && onlineNodes.isNotEmpty,
            label: const Text('Destination node'),
            expandedInsets: EdgeInsets.zero,
            dropdownMenuEntries: [
              for (final node in onlineNodes)
                DropdownMenuEntry(value: node, label: node),
            ],
            onSelected: (value) => setState(() => _node = value),
          ),
          if (onlineNodes.isEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'No online node is available in the current live inventory.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            key: const Key('qemu-create-vmid'),
            controller: _vmidController,
            enabled: !_submitting,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'VMID',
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
            key: const Key('qemu-create-name'),
            controller: _nameController,
            enabled: !_submitting,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'VM name',
              helperMaxLines: 3,
              helperText:
                  '1–63 letters, numbers, or hyphens; no leading/trailing hyphen',
            ),
          ),
          const SizedBox(height: 14),
          const SectionHeading(title: 'Compute and boot'),
          const SizedBox(height: 10),
          DropdownMenu<int>(
            key: const Key('qemu-create-cores'),
            initialSelection: _cores,
            enabled: !_submitting,
            label: const Text('CPU cores'),
            expandedInsets: EdgeInsets.zero,
            dropdownMenuEntries: const [
              DropdownMenuEntry(value: 1, label: '1'),
              DropdownMenuEntry(value: 2, label: '2'),
              DropdownMenuEntry(value: 4, label: '4'),
              DropdownMenuEntry(value: 8, label: '8'),
              DropdownMenuEntry(value: 16, label: '16'),
              DropdownMenuEntry(value: 32, label: '32'),
              DropdownMenuEntry(value: 64, label: '64'),
            ],
            onSelected: (value) {
              if (value != null) setState(() => _cores = value);
            },
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('qemu-create-memory'),
            controller: _memoryController,
            enabled: !_submitting,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Memory (MiB)',
              helperMaxLines: 3,
              helperText: '128–262144 MiB',
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            key: const Key('qemu-create-onboot'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Start at boot'),
            subtitle: const Text(
              'Sets the onboot flag only. This wizard never starts the VM.',
            ),
            value: _onBoot,
            onChanged: _submitting
                ? null
                : (value) => setState(() => _onBoot = value),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Safety boundary',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '• Exact active connection and clean fresh inventory\n'
                    '• Destination node must still be online\n'
                    '• VMID absent locally and free on the server\n'
                    '• VM.Allocate + VM.Config.CPU/Memory/Options\n'
                    '• Exactly one create POST; ambiguous outcomes are locked\n'
                    '• No disk, NIC, storage, ISO, start, HA, pool or restore fields',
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
