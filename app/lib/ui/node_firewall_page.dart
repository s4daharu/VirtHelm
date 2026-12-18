import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/datacenter_firewall.dart';
import '../core/models.dart';
import '../core/node_firewall.dart';
import 'components.dart';
import 'node_brief.dart';
import 'firewall_rules_section.dart';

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
  DatacenterFirewall? _datacenter;
  String? _datacenterError;
  bool _readingDatacenter = false;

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
      _datacenter = null;
      _datacenterError = null;
      _readingDatacenter = false;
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

  Future<void> _readDatacenter() async {
    if (!_current ||
        _readingDatacenter ||
        !widget.controller.canInspectDatacenterFirewall(widget.scope)) {
      return;
    }
    setState(() {
      _datacenter = null;
      _datacenterError = null;
      _readingDatacenter = true;
    });
    DatacenterFirewall? result;
    String? message;
    try {
      result = await widget.controller.inspectDatacenterFirewall(widget.scope);
      if (result == null) message = 'No current datacenter result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Datacenter permission denied. Proxmox checks Sys.Audit at /.'
          : 'Could not read datacenter firewall settings.';
    } catch (_) {
      message = 'Could not read datacenter firewall settings.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _datacenter = result;
      _datacenterError = message;
      _readingDatacenter = false;
    });
  }

  String _datacenterState(DatacenterFirewallState value) => switch (value) {
    DatacenterFirewallState.enabled => 'Enabled',
    DatacenterFirewallState.disabled => 'Disabled',
    DatacenterFirewallState.temporary => 'Temporary enable reported',
    DatacenterFirewallState.notReported => 'Not reported',
    DatacenterFirewallState.unrecognized => 'Unrecognized value',
  };

  String _policy(DatacenterFirewallPolicy value) => switch (value) {
    DatacenterFirewallPolicy.accept => 'Accept',
    DatacenterFirewallPolicy.drop => 'Drop',
    DatacenterFirewallPolicy.reject => 'Reject',
    DatacenterFirewallPolicy.notReported => 'Not reported',
    DatacenterFirewallPolicy.unrecognized => 'Unrecognized value',
  };

  String _label(FirewallSetting setting) => switch (setting) {
    FirewallSetting.enabled => 'Enabled',
    FirewallSetting.disabled => 'Disabled',
    FirewallSetting.notReported => 'Not reported',
    FirewallSetting.unrecognized => 'Unrecognized value',
  };

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final controller = widget.controller;
    final scope = widget.scope;
    final result = current ? _result : null;
    return NodeBriefScaffold(
      appBar: AppBar(
        title: const Text(
          'Firewall settings',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload node firewall settings',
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
              NodeBriefLeafMasthead(name: widget.scope.node),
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
                NodeBriefRow(
                  padding: EdgeInsets.zero,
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
              if (controller.canInspectNodeFirewallRules(scope))
                FirewallRulesSection(
                  key: ValueKey((controller, scope, FirewallRulesTarget.node)),
                  target: FirewallRulesTarget.node,
                  isCurrent: () =>
                      controller.canInspectNodeFirewallRules(scope),
                  read: () => controller.inspectNodeFirewallRules(scope),
                ),
              if (controller.canInspectDatacenterFirewallRules(scope))
                FirewallRulesSection(
                  key: ValueKey((
                    controller,
                    scope,
                    FirewallRulesTarget.datacenter,
                  )),
                  target: FirewallRulesTarget.datacenter,
                  isCurrent: () =>
                      controller.canInspectDatacenterFirewallRules(scope),
                  read: () => controller.inspectDatacenterFirewallRules(scope),
                ),
              if (widget.controller.canInspectDatacenterFirewall(
                widget.scope,
              )) ...[
                const SizedBox(height: 16),
                const SectionHeading(title: 'Datacenter'),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    icon: const Icon(Icons.manage_search_outlined),
                    label: Text(
                      _datacenter == null && _datacenterError == null
                          ? 'Read datacenter settings'
                          : 'Reload datacenter settings',
                    ),
                    onPressed: _readingDatacenter
                        ? null
                        : () => unawaited(_readDatacenter()),
                  ),
                ),
                if (_readingDatacenter)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Reading datacenter firewall settings',
                  )
                else ...[
                  if (_datacenterError case final error?)
                    MessageCard(text: error),
                  if (_datacenter case final data?)
                    NodeBriefRow(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          ListTile(
                            title: const Text('Datacenter firewall'),
                            subtitle: Text(_datacenterState(data.state)),
                          ),
                          ListTile(
                            title: const Text('Input policy'),
                            subtitle: Text(_policy(data.input)),
                          ),
                          ListTile(
                            title: const Text('Output policy'),
                            subtitle: Text(_policy(data.output)),
                          ),
                          ListTile(
                            title: const Text('Forward policy'),
                            subtitle: Text(_policy(data.forward)),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}
