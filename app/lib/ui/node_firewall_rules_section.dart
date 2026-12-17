import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_firewall.dart';
import '../core/node_firewall_rules.dart';
import 'components.dart';

/// Kept inside the enclosing node observation; expiration removes this section.
class NodeFirewallRulesSection extends StatefulWidget {
  const NodeFirewallRulesSection({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<NodeFirewallRulesSection> createState() =>
      _NodeFirewallRulesSectionState();
}

class _NodeFirewallRulesSectionState extends State<NodeFirewallRulesSection>
    with AutomaticKeepAliveClientMixin {
  // A scrolled-out section may keep the bounded projection only while its
  // parent still renders this exact, current firewall settings route.
  @override
  bool get wantKeepAlive => true;

  bool _reading = false;
  NodeFirewallRules? _result;
  String? _error;

  Future<void> _read() async {
    final controller = widget.controller;
    final scope = widget.scope;
    if (_reading || !controller.canInspectNodeFirewallRules(scope)) return;
    setState(() {
      _reading = true;
      _result = null;
      _error = null;
    });
    NodeFirewallRules? result;
    String? message;
    try {
      result = await controller.inspectNodeFirewallRules(scope);
      if (result == null) message = 'No current rule result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Rule permission denied. Proxmox checks Sys.Audit on this node.'
          : 'Could not read this node’s firewall rules.';
    } catch (_) {
      message = 'Could not read this node’s firewall rules.';
    }
    if (!mounted ||
        !identical(widget.controller, controller) ||
        widget.scope != scope ||
        !controller.canInspectNodeFirewallRules(scope)) {
      return;
    }
    setState(() {
      _reading = false;
      _result = result;
      _error = message;
    });
  }

  String _kind(NodeFirewallRuleKind kind) => switch (kind) {
    NodeFirewallRuleKind.input => 'Inbound',
    NodeFirewallRuleKind.output => 'Outbound',
    NodeFirewallRuleKind.forward => 'Forward',
    NodeFirewallRuleKind.group => 'Security group',
    NodeFirewallRuleKind.unrecognized => 'Unrecognized rule type',
  };

  String _action(NodeFirewallRuleAction action) => switch (action) {
    NodeFirewallRuleAction.accept => 'Accept',
    NodeFirewallRuleAction.drop => 'Drop',
    NodeFirewallRuleAction.reject => 'Reject',
    NodeFirewallRuleAction.groupReference => 'Reference only',
    NodeFirewallRuleAction.unrecognized => 'Unrecognized action',
  };

  String _state(FirewallSetting state) => switch (state) {
    FirewallSetting.enabled => 'Enabled in configuration',
    FirewallSetting.disabled => 'Disabled in configuration',
    FirewallSetting.notReported => 'Enable flag not reported',
    FirewallSetting.unrecognized => 'Unrecognized enable flag',
  };

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!widget.controller.canInspectNodeFirewallRules(widget.scope)) {
      return const SizedBox.shrink();
    }
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const SectionHeading(title: 'Node rule summaries'),
        const Text(
          'Configured actions only. Match criteria and live enforcement are not shown.',
        ),
        TextButton(
          key: const Key('load-node-firewall-rules'),
          onPressed: _reading ? null : () => unawaited(_read()),
          child: Text(
            result == null && _error == null
                ? 'Read node rules'
                : 'Reload node rules',
          ),
        ),
        if (_reading)
          const LinearProgressIndicator(semanticsLabel: 'Reading node rules')
        else if (_error case final error?)
          MessageCard(text: error)
        else if (result != null) ...[
          if (result.overLimit)
            const MessageCard(
              tone: MessageTone.warning,
              text: 'Too many rows to check safely. No rules are shown.',
            )
          else if (result.omitted > 0)
            MessageCard(
              tone: MessageTone.warning,
              text: result.omitted == 1
                  ? '1 rule row not shown. Some positions are invalid, repeated or beyond the local limit.'
                  : '${result.omitted} rule rows not shown. Some positions are invalid, repeated or beyond the local limit.',
            )
          else if (result.rows.isEmpty)
            const MessageCard(text: 'No configured node rules were returned.'),
          for (final rule in result.rows)
            ListTile(
              title: Text(
                '${rule.position}: ${_kind(rule.kind)} · ${_action(rule.action)}',
              ),
              subtitle: Text(_state(rule.enabled)),
            ),
        ],
      ],
    );
  }
}
