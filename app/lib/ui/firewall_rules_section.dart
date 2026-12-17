import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_firewall.dart';
import '../core/firewall_rules.dart';
import 'components.dart';

enum FirewallRulesTarget {
  node('node', 'Node', 'on this node'),
  datacenter('datacenter', 'Datacenter', 'at /');

  const FirewallRulesTarget(this.label, this.title, this.aclLocation);
  final String label;
  final String title;
  final String aclLocation;

  bool canRead(AppController controller, NodeObservationScope scope) =>
      switch (this) {
        node => controller.canInspectNodeFirewallRules(scope),
        datacenter => controller.canInspectDatacenterFirewallRules(scope),
      };

  Future<FirewallRules?> read(
    AppController controller,
    NodeObservationScope scope,
  ) => switch (this) {
    node => controller.inspectNodeFirewallRules(scope),
    datacenter => controller.inspectDatacenterFirewallRules(scope),
  };
}

/// Each target has independent state in the enclosing observation.
class FirewallRulesSection extends StatefulWidget {
  const FirewallRulesSection({
    super.key,
    required this.controller,
    required this.scope,
    required this.target,
  });

  final AppController controller;
  final NodeObservationScope scope;
  final FirewallRulesTarget target;

  @override
  State<FirewallRulesSection> createState() => _FirewallRulesSectionState();
}

class _FirewallRulesSectionState extends State<FirewallRulesSection>
    with AutomaticKeepAliveClientMixin {
  // A scrolled-out section may keep the bounded projection only while its
  // parent still renders this exact, current firewall settings route.
  @override
  bool get wantKeepAlive => true;

  bool _reading = false;
  FirewallRules? _result;
  String? _error;

  Future<void> _read() async {
    final controller = widget.controller;
    final scope = widget.scope;
    final target = widget.target;
    if (_reading || !target.canRead(controller, scope)) return;
    setState(() {
      _reading = true;
      _result = null;
      _error = null;
    });
    FirewallRules? result;
    String? message;
    try {
      result = await target.read(controller, scope);
      if (result == null) message = 'No current rule result.';
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'Rule permission denied. Proxmox checks Sys.Audit ${target.aclLocation}.'
          : 'Could not read ${target.label} firewall rules.';
    } catch (_) {
      message = 'Could not read ${target.label} firewall rules.';
    }
    if (!mounted ||
        !identical(widget.controller, controller) ||
        widget.scope != scope ||
        widget.target != target ||
        !target.canRead(controller, scope)) {
      return;
    }
    setState(() {
      _reading = false;
      _result = result;
      _error = message;
    });
  }

  String _kind(FirewallRuleKind kind) => switch (kind) {
    FirewallRuleKind.input => 'Inbound',
    FirewallRuleKind.output => 'Outbound',
    FirewallRuleKind.forward => 'Forward',
    FirewallRuleKind.group => 'Security group',
    FirewallRuleKind.unrecognized => 'Unrecognized rule type',
  };

  String _action(FirewallRuleAction action) => switch (action) {
    FirewallRuleAction.accept => 'Accept',
    FirewallRuleAction.drop => 'Drop',
    FirewallRuleAction.reject => 'Reject',
    FirewallRuleAction.groupReference => 'Reference only',
    FirewallRuleAction.unrecognized => 'Unrecognized action',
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
    final target = widget.target;
    if (!target.canRead(widget.controller, widget.scope)) {
      return const SizedBox.shrink();
    }
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        SectionHeading(title: '${target.title} rule summaries'),
        const Text(
          'Configured actions only. Match criteria and live enforcement are not shown.',
        ),
        TextButton(
          key: Key('load-${target.label}-firewall-rules'),
          onPressed: _reading ? null : () => unawaited(_read()),
          child: Text(
            result == null && _error == null
                ? 'Read ${target.label} rules'
                : 'Reload ${target.label} rules',
          ),
        ),
        if (_reading)
          LinearProgressIndicator(
            semanticsLabel: 'Reading ${target.label} rules',
          )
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
            MessageCard(
              text: 'No configured ${target.label} rules were returned.',
            ),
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
