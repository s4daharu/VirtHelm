import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/guest_firewall.dart';
import 'components.dart';
import 'guest_detail_section.dart';
import 'firewall_rules_section.dart';

class GuestFirewallPage extends StatefulWidget {
  const GuestFirewallPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final GuestFirewallScope scope;

  @override
  State<GuestFirewallPage> createState() => _GuestFirewallPageState();
}

class _GuestFirewallPageState extends State<GuestFirewallPage> {
  GuestFirewall? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.guestFirewallScope(
            profileId: widget.scope.session.profileId,
            generation: widget.scope.session.generation,
            guest: widget.scope.guest,
          ) ==
          widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _checkScope() {
    if (_expired || _current) return;
    setState(() {
      _expired = true;
      _result = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    setState(() {
      _result = null;
      _error = null;
      _loading = true;
    });

    GuestFirewall? result;
    String? message;
    try {
      result = await widget.controller.inspectGuestFirewall(widget.scope);
      if (result == null) message = 'No current result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Permission denied. Proxmox checks VM.Audit on this guest.'
          : 'Could not read firewall settings for this guest.';
    } catch (_) {
      message = 'Could not read firewall settings for this guest.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _result = result;
      _error = message;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final controller = widget.controller;
    final scope = widget.scope;
    final result = current ? _result : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Guest firewall',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload guest firewall settings',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: current && !_loading ? () => unawaited(_read()) : null,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!current)
              const MessageCard(
                text:
                    'This guest is no longer current. Reopen Firewall settings from Configuration.',
              )
            else ...[
              SectionHeading(title: widget.scope.guest.name),
              Text(
                '${widget.scope.guest.kind == 'qemu' ? 'VM' : 'Container'} '
                '${widget.scope.guest.vmid} · ${widget.scope.guest.node}',
              ),
              const Text(
                'Reported settings only. Live enforcement not checked.',
              ),
              const SizedBox(height: 12),
              if (widget.controller.active?.allowInvalidCertificates == true)
                const MessageCard(
                  text:
                      'Certificate verification is disabled for this connection.',
                  tone: MessageTone.warning,
                ),
              if (_loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Reading firewall settings',
                )
              else if (_error case final error?)
                MessageCard(text: error)
              else if (result != null)
                GuestDetailSection(
                  child: Column(
                    children: [
                      for (final option in GuestFirewallOption.values)
                        ListTile(
                          title: Text(option.label),
                          subtitle: Text(result.options[option]!.label),
                        ),
                    ],
                  ),
                ),
              if (controller.canInspectGuestFirewallRules(scope))
                FirewallRulesSection(
                  key: ValueKey((controller, scope, FirewallRulesTarget.guest)),
                  target: FirewallRulesTarget.guest,
                  isCurrent: () =>
                      controller.canInspectGuestFirewallRules(scope),
                  read: () => controller.inspectGuestFirewallRules(scope),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
