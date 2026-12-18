import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/guest_filesystems.dart';
import '../core/models.dart';
import '../core/guest_network.dart' show GuestNetworkAgentUnavailable;
import 'components.dart';
import 'guest_detail_section.dart';

class GuestFilesystemsPage extends StatefulWidget {
  const GuestFilesystemsPage({
    super.key,
    required this.controller,
    required this.initialScope,
  });

  final AppController controller;
  final GuestConfigObservation initialScope;

  @override
  State<GuestFilesystemsPage> createState() => _GuestFilesystemsPageState();
}

class _GuestFilesystemsPageState extends State<GuestFilesystemsPage> {
  GuestConfigObservation? _readScope;
  ({GuestFilesystemInventory inventory, DateTime observedAt})? _result;
  String? _error;
  bool _loading = false;
  int _sequence = 0;

  GuestConfigObservation? get _currentScope {
    final initial = widget.initialScope;
    final scope = widget.controller.guestFilesystemScope(
      profileId: initial.session.profileId,
      generation: initial.session.generation,
      guest: initial.guest,
    );
    return scope?.session == initial.session ? scope : null;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_expire);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_expire);
    super.dispose();
  }

  void _expire() {
    if (_readScope == _currentScope && _readScope != null) return;
    setState(() {
      _sequence++;
      _readScope = null;
      _result = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _load() async {
    final scope = _currentScope;
    if (_loading || scope == null) return;
    final request = ++_sequence;
    setState(() {
      _readScope = scope;
      _result = null;
      _error = null;
      _loading = true;
    });
    bool current() => mounted && _sequence == request && _currentScope == scope;
    try {
      final result = await widget.controller.inspectGuestFilesystems(scope);
      if (current()) setState(() => _result = result);
    } on PveFailure catch (failure) {
      if (!current()) return;
      setState(() {
        _error = switch (failure) {
          GuestNetworkAgentUnavailable() =>
            'The QEMU guest agent is unavailable.',
          PveFailure(status: 403) =>
            'This token cannot read guest filesystems.',
          PveFailure(status: 404) => 'The VM or filesystem API was not found.',
          PveFailure(status: 405 || 501) =>
            'This server does not support the filesystem read.',
          _ => 'Could not read guest filesystems.',
        };
      });
    } catch (_) {
      if (current()) {
        setState(() => _error = 'Could not read guest filesystems.');
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = _currentScope;
    final showRead = scope != null && scope == _readScope;
    final result = showRead ? _result : null;
    final guest = widget.initialScope.guest;
    return Scaffold(
      appBar: AppBar(title: const Text('Filesystems')),
      body: SafeArea(
        child: ListView(
          key: const Key('guest-filesystem-list'),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            if (scope == null)
              const MessageCard(
                title: 'Filesystems hidden',
                text: 'Return to a running VM on the active connection.',
                tone: MessageTone.warning,
              )
            else ...[
              Text(guest.name, style: Theme.of(context).textTheme.titleLarge),
              Text('VM ${guest.vmid} · ${guest.node}'),
              const SizedBox(height: 12),
              if (widget.controller.active?.allowInvalidCertificates == true)
                const MessageCard(
                  title: 'Certificate verification is disabled',
                  text: 'Verify the server before relying on these readings.',
                  tone: MessageTone.warning,
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const Key('reload-guest-filesystems'),
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Read filesystems'),
                ),
              ),
              if (showRead && _loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Reading guest filesystems',
                ),
              if ((showRead ? _error : null) case final error?)
                MessageCard(text: error, tone: MessageTone.warning),
              if (result != null) ...[
                Text(
                  'Guest agent · ${result.observedAt.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC',
                ),
                const SizedBox(height: 8),
                if (result.inventory.scanLimited)
                  const MessageCard(
                    text:
                        'Filesystem list is too large to verify. No readings are shown.',
                    tone: MessageTone.warning,
                  )
                else if (result.inventory.partial)
                  const MessageCard(
                    text: 'Some filesystem readings were omitted or invalid.',
                    tone: MessageTone.warning,
                  ),
                if (!result.inventory.scanLimited &&
                    result.inventory.filesystems.isEmpty)
                  MessageCard(
                    text: result.inventory.partial
                        ? 'No usable filesystem readings.'
                        : 'The guest agent reported no filesystems.',
                  ),
                for (final fs in result.inventory.filesystems)
                  GuestDetailSection(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            fs.mountPoint,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (fs.type case final type?) Text(type),
                          Text(
                            'Used: ${fs.usedBytes == null ? 'Not reported' : formatBytes(fs.usedBytes)}',
                          ),
                          Text(
                            'Total: ${fs.totalBytes == null ? 'Not reported' : formatBytes(fs.totalBytes)}',
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
