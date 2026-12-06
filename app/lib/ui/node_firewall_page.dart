import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_firewall.dart';
import 'components.dart';

class NodeFirewallPage extends StatefulWidget {
  const NodeFirewallPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<NodeFirewallPage> createState() => _NodeFirewallPageState();
}

class _NodeFirewallPageState extends State<NodeFirewallPage> {
  NodeFirewall? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.nodeFirewallScope(widget.scope.node) == widget.scope;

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

    NodeFirewall? result;
    String? message;
    try {
      result = await widget.controller.inspectNodeFirewall(widget.scope);
      if (result == null) message = 'No current result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Permission denied. Proxmox checks Sys.Audit on this node.'
          : 'Could not read firewall settings from this node.';
    } catch (_) {
      message = 'Could not read firewall settings from this node.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _result = result;
      _error = message;
      _loading = false;
    });
  }

  String _label(FirewallSetting setting) => switch (setting) {
    FirewallSetting.enabled => 'Enabled',
    FirewallSetting.disabled => 'Disabled',
    FirewallSetting.notReported => 'Not reported',
    FirewallSetting.unrecognized => 'Unrecognized value',
  };

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final result = current ? _result : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Firewall settings',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload firewall settings',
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
                    'This node is no longer current. Reopen Firewall settings from Inspect.',
              )
            else ...[
              SectionHeading(title: widget.scope.node),
              const Text(
                'Reported settings only. Live enforcement not checked.',
              ),
              const SizedBox(height: 12),
              if (_loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Reading firewall settings',
                )
              else if (_error case final error?)
                MessageCard(text: error)
              else if (result != null)
                Card(
                  child: Column(
                    children: [
                      for (final flag in NodeFirewallFlag.values)
                        ListTile(
                          title: Text(flag.label),
                          subtitle: Text(_label(result.settings[flag]!)),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
