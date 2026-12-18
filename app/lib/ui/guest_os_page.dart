import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/guest_network.dart' show GuestNetworkAgentUnavailable;
import '../core/guest_os.dart';
import '../core/models.dart';
import 'components.dart';
import 'guest_detail_section.dart';

class GuestOsPage extends StatefulWidget {
  const GuestOsPage({
    super.key,
    required this.controller,
    required this.initialScope,
  });

  final AppController controller;
  final GuestConfigObservation initialScope;

  @override
  State<GuestOsPage> createState() => _GuestOsPageState();
}

class _GuestOsPageState extends State<GuestOsPage> {
  GuestConfigObservation? _scope;
  ({GuestOsReport report, DateTime observedAt})? _result;
  String? _error;
  bool _loading = false;
  int _sequence = 0;

  GuestConfigObservation? get _currentScope {
    final initial = widget.initialScope;
    final current = widget.controller.guestOsScope(
      profileId: initial.session.profileId,
      generation: initial.session.generation,
      guest: initial.guest,
    );
    return current?.session == initial.session ? current : null;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_expire);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_expire);
    super.dispose();
  }

  void _expire() {
    if (_scope != null && _scope == _currentScope) return;
    setState(() {
      _sequence++;
      _scope = null;
      _result = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    final scope = _currentScope;
    if (_loading || scope == null) return;
    final request = ++_sequence;
    bool current() => mounted && _sequence == request && _currentScope == scope;
    setState(() {
      _scope = scope;
      _result = null;
      _error = null;
      _loading = true;
    });
    try {
      final result = await widget.controller.inspectGuestOs(scope);
      if (current()) setState(() => _result = result);
    } on PveFailure catch (failure) {
      if (!current()) return;
      setState(() {
        _error = switch (failure) {
          GuestNetworkAgentUnavailable() =>
            'The QEMU guest agent is unavailable.',
          PveFailure(status: 403) => 'This token cannot read the guest OS.',
          PveFailure(status: 404) => 'The VM or guest OS API was not found.',
          PveFailure(status: 405 || 501) =>
            'The server does not support this read.',
          _ => 'Could not read the guest OS.',
        };
      });
    } catch (_) {
      if (current()) setState(() => _error = 'Could not read the guest OS.');
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Widget _reported(String label, String value) =>
      ListTile(title: Text(label), subtitle: Text(value));

  @override
  Widget build(BuildContext context) {
    final scope = _currentScope;
    final visible = scope != null && scope == _scope;
    final result = visible ? _result : null;
    final report = result?.report;
    final guest = widget.initialScope.guest;
    return Scaffold(
      appBar: AppBar(title: const Text('Guest OS')),
      body: SafeArea(
        child: ListView(
          key: const Key('guest-os-list'),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            if (scope == null)
              const MessageCard(
                title: 'Guest OS hidden',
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
                  text: 'Verify the server before relying on this report.',
                  tone: MessageTone.warning,
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const Key('reload-guest-os'),
                  onPressed: _loading ? null : _read,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Read guest OS'),
                ),
              ),
              if (visible && _loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Reading guest OS',
                ),
              if ((visible ? _error : null) case final error?)
                MessageCard(text: error, tone: MessageTone.warning),
              if (result != null && report != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Guest agent · ${result.observedAt.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC',
                ),
                if (report.isEmpty)
                  const MessageCard(text: 'No usable OS details were reported.')
                else
                  GuestDetailSection(
                    child: Column(
                      children: [
                        if (report.name case final value?)
                          _reported('Operating system', value),
                        if (report.kernelRelease case final value?)
                          _reported('Kernel or OS build', value),
                        if (report.machine case final value?)
                          _reported('Architecture', value),
                      ],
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
