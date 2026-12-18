import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/guest_network.dart';
import '../core/models.dart';
import 'components.dart';
import 'guest_detail_section.dart';

class GuestNetworkPage extends StatefulWidget {
  const GuestNetworkPage({
    super.key,
    required this.controller,
    required this.initialScope,
  });

  final AppController controller;
  final GuestNetworkScope initialScope;

  @override
  State<GuestNetworkPage> createState() => _GuestNetworkPageState();
}

class _GuestNetworkPageState extends State<GuestNetworkPage> {
  static const _clipboard = MethodChannel(
    'com.s4daharu.virthelm/guest_address_clipboard',
  );

  GuestNetworkScope? _viewScope;
  ({GuestNetworkInventory inventory, DateTime observedAt})? _result;
  String? _error;
  bool _loading = false;
  bool _needsReload = false;
  bool _connectionChanged = false;
  int _request = 0;

  bool get _isLxc => widget.initialScope.guest.kind == 'lxc';

  GuestNetworkScope? get _scope {
    final initial = widget.initialScope;
    return widget.controller.guestNetworkScope(
      profileId: initial.session.profileId,
      generation: initial.session.generation,
      guest: initial.guest,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_recheck);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_recheck);
    super.dispose();
  }

  void _recheck() {
    if (_connectionChanged) return;
    final scope = _scope;
    final initial = widget.initialScope.session;
    final controller = widget.controller;
    final changed =
        controller.connectionGeneration != initial.generation ||
        controller.active?.id != initial.profileId ||
        (scope != null && scope.session != initial);
    setState(() {
      if (changed || scope != _viewScope) {
        _request++;
        _viewScope = null;
        _loading = false;
        _result = null;
        _error = null;
        _needsReload = true;
        _connectionChanged = changed;
      }
    });
  }

  Future<void> _load() async {
    final scope = _scope;
    if (_connectionChanged ||
        _loading ||
        scope == null ||
        scope.session != widget.initialScope.session) {
      return;
    }
    final request = ++_request;
    setState(() {
      _viewScope = scope;
      _loading = true;
      _needsReload = false;
      _result = null;
      _error = null;
    });
    bool current() => mounted && request == _request && _scope == scope;
    try {
      final result = await widget.controller.inspectGuestNetwork(scope);
      if (!current()) return;
      setState(() {
        _result = result;
        if (result == null) _needsReload = true;
      });
    } on PveFailure catch (error) {
      if (!current()) return;
      setState(() {
        _error = switch (error) {
          GuestNetworkAgentUnavailable() =>
            'Proxmox reported that the QEMU guest agent is not available.',
          PveFailure(status: 403) =>
            _isLxc
                ? 'This token cannot read container addresses.'
                : 'This token cannot read guest-agent addresses.',
          PveFailure(status: 404) =>
            _isLxc
                ? 'Proxmox did not find this container or its interface API.'
                : 'Proxmox did not find this VM or its guest-agent network API.',
          PveFailure(status: 405 || 501) =>
            'This server does not expose the reviewed guest network read.',
          _ => error.message,
        };
      });
    } catch (_) {
      if (current()) {
        setState(() => _error = 'Could not read guest IP addresses.');
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _copyAddress(
    GuestNetworkAddress address,
    GuestNetworkScope scope,
    GuestNetworkInventory inventory,
  ) async {
    bool current() =>
        mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        !_connectionChanged &&
        _scope == scope &&
        _viewScope == scope &&
        identical(_result?.inventory, inventory);
    if (!current() || !inventory.addresses.contains(address)) return;

    String? outcome;
    try {
      outcome = await _clipboard.invokeMethod<String>(
        'copyAddress',
        address.address,
      );
    } on PlatformException {
      // Never fall back to an unmarked clipboard write.
    } on MissingPluginException {
      // Native clipboard protection is unavailable outside Android.
    }
    if (!mounted || !current() || outcome == 'systemFeedback') return;
    final message = switch (outcome) {
      'copied' => 'IP address copied.',
      'protected' => 'Copy is disabled while screen capture protection is on.',
      _ => 'Could not copy the IP address.',
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final canRead =
        !_connectionChanged && scope?.session == widget.initialScope.session;
    final visible = canRead && scope == _viewScope ? _result : null;
    final error = canRead && scope == _viewScope ? _error : null;
    final loading = canRead && scope == _viewScope && _loading;
    final guest = widget.initialScope.guest;
    final addresses =
        visible?.inventory.addresses ?? const <GuestNetworkAddress>[];
    final observed = visible?.observedAt
        .toUtc()
        .toIso8601String()
        .split('.')
        .first
        .replaceFirst('T', ' ');
    return Scaffold(
      appBar: AppBar(title: const Text('Guest network')),
      body: ListView(
        key: const Key('guest-network-list'),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          if (_connectionChanged)
            const MessageCard(
              title: 'Connection changed',
              text:
                  'Return to the guest to read addresses in the active connection.',
              tone: MessageTone.warning,
            )
          else if (!canRead)
            const MessageCard(
              title: 'Guest or inventory unavailable',
              text:
                  'Return to a running guest on a current connection and try again.',
              tone: MessageTone.warning,
            )
          else ...[
            Text(guest.name, style: Theme.of(context).textTheme.titleLarge),
            Text(
              '${_isLxc ? 'Container' : 'VM'} ${guest.vmid} · ${guest.node}',
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const Key('reload-guest-network'),
                onPressed: loading ? null : _load,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Read addresses'),
              ),
            ),
            const SizedBox(height: 10),
            if (loading)
              Semantics(
                liveRegion: true,
                child: MessageCard(
                  text: _isLxc
                      ? 'Reading container interfaces…'
                      : 'Reading QEMU guest agent…',
                ),
              )
            else if (error != null)
              MessageCard(text: error, tone: MessageTone.warning)
            else if (visible != null && scope != null) ...[
              const SectionHeading(title: 'Reported IP addresses'),
              Text(
                '${_isLxc ? 'Proxmox container interfaces' : 'QEMU guest agent'} · $observed UTC',
              ),
              if (visible.inventory.truncated ||
                  visible.inventory.malformedRecords > 0)
                const MessageCard(
                  text: 'The response was incomplete or unreadable in part.',
                  tone: MessageTone.warning,
                ),
              if (addresses.isEmpty)
                const MessageCard(
                  text: 'No usable addresses were reported in this read.',
                ),
              for (final address in addresses)
                GuestDetailSection(
                  child: ListTile(
                    title: Text('${address.address}/${address.prefix}'),
                    trailing: IconButton(
                      tooltip: 'Copy IP address ${address.address}',
                      icon: const Icon(Icons.copy_rounded),
                      onPressed: () =>
                          _copyAddress(address, scope, visible.inventory),
                    ),
                    subtitle: Text(
                      '${address.interface} · ${address.isIpv6 ? 'IPv6' : 'IPv4'}'
                      '${address.isLinkLocal ? ' · Link-local' : ''}',
                    ),
                  ),
                ),
            ] else if (_needsReload || _viewScope != scope)
              const MessageCard(
                text: 'Read again to use the current inventory.',
              ),
          ],
        ],
      ),
    );
  }
}
