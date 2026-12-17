import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/device_connectivity.dart';
import '../core/models.dart';
import 'background_checks_page.dart';
import 'components.dart';
import 'connect_page.dart';
import 'pbs_browser_page.dart';
import 'connection_audit_page.dart';
import 'operation_review_dialog.dart';
import 'offline_cache_clear_dialog.dart';
import 'saved_offline_counts_dialog.dart';

enum _ConnectionAction {
  scheduledChecks,
  edit,
  previewSavedCounts,
  clearOfflineData,
  remove,
}

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({
    super.key,
    required this.controller,
    this.chooserMode = false,
  });

  final AppController controller;
  final bool chooserMode;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage> {
  String? testingProfileId;
  String? removingProfileId;

  bool get _operationBusy =>
      testingProfileId != null ||
      removingProfileId != null ||
      widget.controller.connecting;

  bool _matchesSavedProfile(ConnectionProfile reviewed) {
    final matches = widget.controller.profiles.where(
      (item) => item.id == reviewed.id,
    );
    if (matches.length != 1) return false;
    final current = matches.single;
    return current.name == reviewed.name &&
        current.endpoint == reviewed.endpoint &&
        current.allowInvalidCertificates == reviewed.allowInvalidCertificates;
  }

  bool _allowAction(ConnectionProfile profile) =>
      mounted && !_operationBusy && _matchesSavedProfile(profile);

  void _showChangedProfile() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Connection changed. Review it again before continuing.'),
      ),
    );
  }

  Future<void> _openAdd() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectPage(controller: widget.controller),
      ),
    );
  }

  Future<void> _openEdit(ConnectionProfile profile) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ConnectPage(controller: widget.controller, profile: profile),
      ),
    );
  }

  Future<void> _activate(ConnectionProfile profile) async {
    await widget.controller.activate(profile);
  }

  Future<void> _openBackgroundChecks(ConnectionProfile profile) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BackgroundChecksPage(
          controller: widget.controller,
          profile: profile,
        ),
      ),
    );
  }

  Future<bool> _confirmInsecureTest(ConnectionProfile profile) async {
    if (!profile.allowInvalidCertificates) return true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => OperationReviewDialog(
        title: 'Test without certificate verification?',
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Test without verification'),
          ),
        ],
        children: [
          Text(
            profile.name,
            style: Theme.of(dialogContext).textTheme.titleSmall,
          ),
          Text('Server: ${profile.endpoint}'),
          const SizedBox(height: 10),
          const Text(
            'This saved connection disables certificate and hostname verification. '
            'The test cannot prove the server’s identity and will not change the saved TLS setting.',
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _test(ConnectionProfile profile) async {
    if (!_allowAction(profile) || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (!await _confirmInsecureTest(profile) || !mounted) return;
    if (!_allowAction(profile)) {
      _showChangedProfile();
      return;
    }
    setState(() => testingProfileId = profile.id);
    try {
      final result = await widget.controller.testSavedConnection(profile.id);
      if (!mounted) return;
      if (!_matchesSavedProfile(profile)) {
        _showChangedProfile();
        return;
      }
      await _showCheckResult(profile, result);
    } on Object catch (error) {
      if (!mounted) return;
      final message = error is PveFailure
          ? error.message
          : error is FormatException
          ? error.message
          : 'Could not test this connection. Check local secure storage and try again.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => testingProfileId = null);
    }
  }

  Future<void> _showCheckResult(
    ConnectionProfile profile,
    ConnectionCheckResult result,
  ) async {
    final tls = result.certificateVerificationEnabled
        ? 'Certificate and hostname verification passed.'
        : 'TLS identity verification was disabled for this check.';
    final inventory = result.inventoryAccessible
        ? 'Inventory access confirmed: ${result.nodeCount} node(s), '
              '${result.guestCount} workload(s).'
        : result.permissionLimited
        ? 'The server responded, but the API token cannot read cluster '
              'inventory. ${result.inventoryMessage ?? 'Check token privileges.'}'
        : 'Inventory access could not be confirmed.';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => OperationReviewDialog(
        title: !result.inventoryAccessible
            ? 'Limited connection access'
            : result.certificateVerificationEnabled
            ? 'Connection verified'
            : 'Server responded',
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Done'),
          ),
        ],
        children: [
          Text(
            profile.name,
            style: Theme.of(dialogContext).textTheme.titleMedium,
          ),
          Text('PVE ${result.serverVersion}'),
          const SizedBox(height: 12),
          const SectionHeading(title: 'Server identity'),
          Text(tls),
          const SizedBox(height: 12),
          const SectionHeading(title: 'Inventory'),
          Text(inventory),
        ],
      ),
    );
  }

  Future<void> _remove(ConnectionProfile profile) async {
    if (!_allowAction(profile) || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => OperationReviewDialog(
        title: 'Remove connection?',
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
        children: [
          Text(
            profile.name,
            style: Theme.of(dialogContext).textTheme.titleSmall,
          ),
          Text(profile.endpoint),
          const SizedBox(height: 10),
          const Text(
            'Removes this saved connection and its token from this device. '
            'It does not revoke the token on the Proxmox server.',
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!_allowAction(profile)) {
      _showChangedProfile();
      return;
    }
    setState(() => removingProfileId = profile.id);
    try {
      await widget.controller.deleteProfile(profile.id);
      if (!mounted) return;
      if (widget.controller.profiles.isEmpty &&
          !widget.chooserMode &&
          Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove stored connection.')),
        );
      }
    } finally {
      if (mounted) setState(() => removingProfileId = null);
    }
  }

  Widget _stateChip(ConnectionProfile profile) {
    final controller = widget.controller;
    if (controller.active?.id != profile.id) {
      return const Chip(
        avatar: Icon(Icons.bookmark_outline_rounded, size: 17),
        label: Text('Saved'),
      );
    }
    if (controller.deviceNetworkState == DeviceNetworkState.unavailable) {
      return const Chip(
        avatar: Icon(Icons.wifi_off_rounded, size: 17),
        label: Text('Offline'),
      );
    }
    if (controller.message != null) {
      return const Chip(
        avatar: Icon(Icons.warning_amber_rounded, size: 17),
        label: Text('Needs attention'),
      );
    }
    if (controller.inventory == null) {
      return Chip(
        avatar: const Icon(Icons.sync_rounded, size: 17),
        label: Text(
          controller.connecting ? 'Connecting' : 'Waiting for inventory',
        ),
      );
    }
    if (controller.inventoryWarning != null) {
      return const Chip(
        avatar: Icon(Icons.warning_amber_rounded, size: 17),
        label: Text('Partial inventory'),
      );
    }
    if (controller.isInventoryFresh) {
      return const Chip(
        avatar: Icon(Icons.check_circle_outline_rounded, size: 17),
        label: Text('Live'),
      );
    }
    return const Chip(
      avatar: Icon(Icons.history_rounded, size: 17),
      label: Text('Last observed'),
    );
  }

  Widget _profileCard(ConnectionProfile profile) {
    final controller = widget.controller;
    final active = controller.active?.id == profile.id;
    final testing = testingProfileId == profile.id;
    final disabled = _operationBusy;
    final notice = controller.message ?? controller.inventoryWarning;
    final audit = active ? controller.connectionAuditSession : null;
    return Card(
      key: ValueKey('connection-card-${profile.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  child: Icon(active ? Icons.dns_rounded : Icons.dns_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    profile.name,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                PopupMenuButton<_ConnectionAction>(
                  key: ValueKey('connection-actions-${profile.id}'),
                  tooltip: 'Actions for ${profile.name}',
                  enabled: !disabled,
                  onSelected: (action) {
                    if (!_allowAction(profile)) return;
                    switch (action) {
                      case _ConnectionAction.scheduledChecks:
                        _openBackgroundChecks(profile);
                      case _ConnectionAction.edit:
                        _openEdit(profile);
                      case _ConnectionAction.previewSavedCounts:
                        if (!widget.chooserMode) {
                          unawaited(
                            showSavedOfflineCountsReview(
                              context,
                              controller,
                              profile,
                            ),
                          );
                        }
                      case _ConnectionAction.clearOfflineData:
                        if (!widget.chooserMode) {
                          unawaited(
                            showOfflineCacheClearReview(
                              context,
                              controller,
                              profile,
                            ),
                          );
                        }
                      case _ConnectionAction.remove:
                        _remove(profile);
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      key: ValueKey(
                        'connection-background-checks-${profile.id}',
                      ),
                      value: _ConnectionAction.scheduledChecks,
                      child: const Text('Scheduled checks'),
                    ),
                    PopupMenuItem(
                      key: ValueKey('connection-edit-${profile.id}'),
                      value: _ConnectionAction.edit,
                      child: const Text('Edit connection'),
                    ),
                    if (!widget.chooserMode &&
                        controller.canReviewInactiveSavedCounts(profile))
                      const PopupMenuItem(
                        value: _ConnectionAction.previewSavedCounts,
                        child: Text('Preview saved counts'),
                      ),
                    if (!widget.chooserMode)
                      PopupMenuItem(
                        key: ValueKey('connection-clear-offline-${profile.id}'),
                        value: _ConnectionAction.clearOfflineData,
                        child: const Text('Clear offline data'),
                      ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      key: ValueKey('connection-remove-${profile.id}'),
                      value: _ConnectionAction.remove,
                      child: Text(
                        'Remove connection',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              profile.endpoint,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _stateChip(profile),
                Chip(
                  backgroundColor: profile.allowInvalidCertificates
                      ? Theme.of(context).colorScheme.errorContainer
                      : null,
                  avatar: Icon(
                    profile.allowInvalidCertificates
                        ? Icons.warning_amber_rounded
                        : Icons.verified_user_outlined,
                    size: 17,
                  ),
                  label: Text(
                    profile.allowInvalidCertificates
                        ? 'TLS UNVERIFIED'
                        : 'TLS verification on',
                    style: profile.allowInvalidCertificates
                        ? TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onErrorContainer,
                          )
                        : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              profile.lastServerVersion == null
                  ? 'PVE version not observed'
                  : 'PVE ${profile.lastServerVersion} • last observed',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (active && notice != null) ...[
              const SizedBox(height: 12),
              MessageCard(text: notice, tone: MessageTone.warning),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!active)
                  FilledButton.tonalIcon(
                    key: ValueKey('connection-use-${profile.id}'),
                    onPressed: disabled ? null : () => _activate(profile),
                    icon: const Icon(Icons.login_rounded),
                    label: const Text('Use connection'),
                  ),
                OutlinedButton.icon(
                  key: ValueKey('connection-test-${profile.id}'),
                  onPressed: disabled ? null : () => _test(profile),
                  icon: testing
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.fact_check_outlined),
                  label: Text(testing ? 'Testing…' : 'Test'),
                ),
                if (audit != null)
                  OutlinedButton.icon(
                    key: ValueKey('connection-read-access-${profile.id}'),
                    onPressed: disabled
                        ? null
                        : () {
                            if (!_allowAction(profile) ||
                                controller.connectionAuditSession != audit) {
                              return;
                            }
                            unawaited(
                              Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => ConnectionAuditPage(
                                    controller: controller,
                                    session: audit,
                                  ),
                                ),
                              ),
                            );
                          },
                    icon: const Icon(Icons.verified_user_outlined),
                    label: const Text('Read access'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final profiles = widget.controller.profiles;
      final activeId = widget.controller.active?.id;
      final active = profiles.where((profile) => profile.id == activeId);
      final others = profiles.where((profile) => profile.id != activeId);
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !widget.chooserMode,
          title: Text(widget.chooserMode ? 'Choose connection' : 'Connections'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 30),
            children: [
              if (widget.chooserMode) ...[
                const WorkspaceIntro(
                  icon: Icons.hub_outlined,
                  eyebrow: 'CONNECTIONS',
                  title: 'Choose where to connect',
                  description:
                      'Select a saved server or add a new one. '
                      'VirtHelm won’t connect until you choose.',
                ),
                const SizedBox(height: 16),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SectionHeading(
                    title: profiles.isEmpty
                        ? 'No saved connections'
                        : '${profiles.length} saved connection${profiles.length == 1 ? '' : 's'}',
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('connections-add'),
                    onPressed: _operationBusy ? null : _openAdd,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (profiles.isEmpty)
                const MessageCard(
                  icon: Icons.dns_outlined,
                  title: 'No connections yet',
                  text:
                      'Add a Proxmox VE server and verify its API token before use.',
                )
              else ...[
                if (active.isNotEmpty) ...[
                  const SectionHeading(title: 'Active connection'),
                  const SizedBox(height: 6),
                  for (final profile in active) _profileCard(profile),
                  const SizedBox(height: 14),
                ],
                if (others.isNotEmpty) ...[
                  if (active.isNotEmpty)
                    const SectionHeading(title: 'Other saved connections'),
                  const SizedBox(height: 6),
                  for (final profile in others) ...[
                    _profileCard(profile),
                    const SizedBox(height: 10),
                  ],
                ],
              ],
              const SizedBox(height: 10),
              OpenPbsBrowserButton(
                presetRepository:
                    widget.controller.repository.pbsEndpointPresets,
              ),
              const SizedBox(height: 10),
              Text(
                'Connection tests are read-only. They check the configured '
                'HTTPS origin, PVE version and cluster-inventory permission. '
                'They never submit guest actions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    },
  );
}
