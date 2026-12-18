import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/connection_audit.dart';
import '../core/models.dart';
import 'components.dart';
import 'settings_ledger.dart';

class ConnectionAuditPage extends StatefulWidget {
  const ConnectionAuditPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final ConnectionAuditSession session;

  @override
  State<ConnectionAuditPage> createState() => _ConnectionAuditPageState();
}

class _ConnectionAuditPageState extends State<ConnectionAuditPage> {
  ConnectionAuditTarget _target = ConnectionAuditTarget.cluster;
  GuestPermissionSnapshot? _snapshot;
  String? _error;
  bool _loading = false;
  bool _invalidated = false;
  int _request = 0;

  bool get _current =>
      !_invalidated &&
      widget.controller.connectionAuditSession == widget.session;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scopeChanged);
    unawaited(_read(ConnectionAuditTarget.cluster));
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scopeChanged);
    super.dispose();
  }

  void _scopeChanged() {
    if (!mounted || _invalidated) return;
    if (!_current) {
      setState(() {
        _request++;
        _invalidated = true;
        _snapshot = null;
        _error = null;
        _loading = false;
        _target = ConnectionAuditTarget.cluster;
      });
      return;
    }
    if (_target.kind != ConnectionAuditKind.cluster &&
        !widget.controller
            .connectionAuditTargets(widget.session)
            .contains(_target)) {
      setState(() {
        _request++;
        _snapshot = null;
        _loading = false;
        _target = ConnectionAuditTarget.cluster;
        _error =
            'The selected scope is no longer available. Choose a scope to check again.';
      });
    }
  }

  Future<void> _read(ConnectionAuditTarget target) async {
    if (!_current || _loading) return;
    final request = ++_request;
    setState(() {
      _target = target;
      _snapshot = null;
      _error = null;
      _loading = true;
    });
    GuestPermissionSnapshot? result;
    String? error;
    try {
      result = await widget.controller.inspectConnectionAudit(
        widget.session,
        target,
      );
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'This token cannot read its permission report for this scope.'
          : 'Could not read permissions from Proxmox.';
    } catch (_) {
      error = 'Could not read permissions from Proxmox.';
    }
    if (!mounted || !_current || request != _request) return;
    setState(() {
      _snapshot = result;
      _error =
          error ??
          (result == null
              ? 'No current permission report is available.'
              : null);
      _loading = false;
    });
  }

  Future<void> _chooseScope() async {
    if (!_current || _loading) return;
    final selected = await showDialog<ConnectionAuditTarget>(
      context: context,
      builder: (dialogContext) => AnimatedBuilder(
        animation: widget.controller,
        builder: (_, _) {
          if (!_current) {
            return SimpleDialog(
              title: const Text('Read access expired'),
              children: [
                SimpleDialogOption(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Close'),
                ),
              ],
            );
          }
          final available = widget.controller.connectionAuditTargets(
            widget.session,
          );
          SimpleDialogOption option(ConnectionAuditTarget target) =>
              SimpleDialogOption(
                key: ValueKey('audit-scope-${target.path}'),
                onPressed: available.contains(target)
                    ? () => Navigator.of(dialogContext).pop(target)
                    : null,
                child: Text(_scopeName(target)),
              );
          return SimpleDialog(
            title: const Text('Choose access scope'),
            children: [
              option(ConnectionAuditTarget.cluster),
              for (final target in available.nodes.values) option(target),
              for (final target in available.storages.values) option(target),
              if (available.nodes.values.isEmpty &&
                  available.storages.values.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Node and storage scopes need fresh visible inventory.',
                  ),
                ),
              if (available.nodes.truncated || available.storages.truncated)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Showing up to ${ConnectionAuditTargets.maxEach} IDs of each kind.',
                  ),
                ),
            ],
          );
        },
      ),
    );
    if (!mounted || !_current || selected == null) return;
    if (!widget.controller
        .connectionAuditTargets(widget.session)
        .contains(selected)) {
      return;
    }
    await _read(selected);
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final snapshot = current ? _snapshot : null;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Read access')),
      body: SafeArea(
        child: ListView(
          key: const Key('connection-audit-list'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            const SectionHeading(title: 'Audit access', trailing: 'READ ONLY'),
            const SizedBox(height: 8),
            if (!current)
              const MessageCard(
                text:
                    'This report is no longer current. Reopen Read access to check again.',
              )
            else ...[
              Text(
                'Audit grants at one path. APIs may need other permissions.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              Text(_scopeName(_target), style: theme.textTheme.titleMedium),
              Text(
                _target.path,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.secondary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    key: const Key('choose-connection-audit-scope'),
                    onPressed: _loading ? null : _chooseScope,
                    child: const Text('Choose scope'),
                  ),
                  OutlinedButton(
                    key: const Key('reload-connection-audit'),
                    onPressed: _loading
                        ? null
                        : () => unawaited(_read(_target)),
                    child: const Text('Check again'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Reading token permissions',
                )
              else if (_error != null)
                MessageCard(text: _error!)
              else if (snapshot != null)
                _GrantEntry(target: _target, snapshot: snapshot),
            ],
          ],
        ),
      ),
    );
  }
}

String _scopeName(ConnectionAuditTarget target) => switch (target.kind) {
  ConnectionAuditKind.cluster => 'Cluster',
  ConnectionAuditKind.node => 'Node: ${target.id}',
  ConnectionAuditKind.storage => 'Storage: ${target.id}',
};

class _GrantEntry extends StatelessWidget {
  const _GrantEntry({required this.target, required this.snapshot});
  final ConnectionAuditTarget target;
  final GuestPermissionSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final status = readAuditGrant(target, snapshot);
    final incomplete = snapshot.truncated || snapshot.malformedPrivileges > 0;
    return SettingsRule(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              target.privilege,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(switch (status) {
              AuditGrantStatus.reported => 'Audit grant reported',
              AuditGrantStatus.notListed =>
                'Audit grant not listed at this path',
              AuditGrantStatus.unknown => 'Audit grant could not be determined',
            }),
            if (!snapshot.exactPathReported)
              const Text(
                'Proxmox did not return a permission map for this exact path.',
              ),
            if (incomplete)
              const Text('Some permission data was unreadable or truncated.'),
          ],
        ),
      ),
    );
  }
}
