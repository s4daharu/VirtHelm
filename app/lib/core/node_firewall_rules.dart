import 'node_firewall.dart';

final _reviewedVersion = RegExp(r'^(?:8\.4|9\.2)(?:\.\d+)?(?:-\d+)?$');

bool supportsNodeFirewallRulesVersion(String? version) =>
    version != null && _reviewedVersion.hasMatch(version);

enum NodeFirewallRuleKind { input, output, forward, group, unrecognized }

enum NodeFirewallRuleAction {
  accept,
  drop,
  reject,
  groupReference,
  unrecognized,
}

typedef NodeFirewallRule = ({
  int position,
  NodeFirewallRuleKind kind,
  NodeFirewallRuleAction action,
  FirewallSetting enabled,
});

/// Projection, not a rule evaluator: never retain raw matches or identifiers.
final class NodeFirewallRules {
  const NodeFirewallRules._(this.rows, this.omitted, {this.overLimit = false});

  static const maxRows = 128;
  static const maxScanRows = 1024;

  final List<NodeFirewallRule> rows;
  final int omitted;
  final bool overLimit;

  factory NodeFirewallRules.fromRows(List<Object?> raw) {
    if (raw.length > maxScanRows) {
      return NodeFirewallRules._(const [], raw.length, overLimit: true);
    }
    final seen = <int>{};
    final rows = <int, NodeFirewallRule>{};
    for (final entry in raw) {
      if (entry is! Map) continue;
      final position = entry['pos'];
      if (position is! int || position < 0) continue;
      if (!seen.add(position)) {
        rows.remove(position);
        continue;
      }
      final kind = switch (entry['type']) {
        'in' => NodeFirewallRuleKind.input,
        'out' => NodeFirewallRuleKind.output,
        'forward' => NodeFirewallRuleKind.forward,
        'group' => NodeFirewallRuleKind.group,
        _ => NodeFirewallRuleKind.unrecognized,
      };
      final action = switch (kind) {
        NodeFirewallRuleKind.group => NodeFirewallRuleAction.groupReference,
        NodeFirewallRuleKind.unrecognized =>
          NodeFirewallRuleAction.unrecognized,
        _ => switch (entry['action']) {
          'ACCEPT' => NodeFirewallRuleAction.accept,
          'DROP' => NodeFirewallRuleAction.drop,
          'REJECT' => NodeFirewallRuleAction.reject,
          _ => NodeFirewallRuleAction.unrecognized,
        },
      };
      final enabled = switch (entry['enable']) {
        0 when entry['enable'] is int => FirewallSetting.disabled,
        1 when entry['enable'] is int => FirewallSetting.enabled,
        _ when !entry.containsKey('enable') => FirewallSetting.notReported,
        _ => FirewallSetting.unrecognized,
      };
      rows[position] = (
        position: position,
        kind: kind,
        action: action,
        enabled: enabled,
      );
    }
    final sorted = rows.values.toList()
      ..sort((a, b) => a.position.compareTo(b.position));
    final shown = List<NodeFirewallRule>.unmodifiable(sorted.take(maxRows));
    return NodeFirewallRules._(shown, raw.length - shown.length);
  }
}
