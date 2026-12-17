import 'node_firewall.dart';

final _reviewedVersion = RegExp(r'^(?:8\.4|9\.2)(?:\.\d+)?(?:-\d+)?$');

bool supportsFirewallRulesVersion(String? version) =>
    version != null && _reviewedVersion.hasMatch(version);

enum FirewallRuleKind { input, output, forward, group, unrecognized }

enum FirewallRuleAction { accept, drop, reject, groupReference, unrecognized }

typedef FirewallRule = ({
  int position,
  FirewallRuleKind kind,
  FirewallRuleAction action,
  FirewallSetting enabled,
});

/// Projection, not a rule evaluator: never retain raw matches or identifiers.
final class FirewallRules {
  const FirewallRules._(this.rows, this.omitted, {this.overLimit = false});

  static const maxRows = 128;
  static const maxScanRows = 1024;

  final List<FirewallRule> rows;
  final int omitted;
  final bool overLimit;

  factory FirewallRules.fromRows(List<Object?> raw) {
    if (raw.length > maxScanRows) {
      return FirewallRules._(const [], raw.length, overLimit: true);
    }
    final seen = <int>{};
    final rows = <int, FirewallRule>{};
    for (final entry in raw) {
      if (entry is! Map) continue;
      final position = entry['pos'];
      if (position is! int || position < 0) continue;
      if (!seen.add(position)) {
        rows.remove(position);
        continue;
      }
      final kind = switch (entry['type']) {
        'in' => FirewallRuleKind.input,
        'out' => FirewallRuleKind.output,
        'forward' => FirewallRuleKind.forward,
        'group' => FirewallRuleKind.group,
        _ => FirewallRuleKind.unrecognized,
      };
      final action = switch (kind) {
        FirewallRuleKind.group => FirewallRuleAction.groupReference,
        FirewallRuleKind.unrecognized => FirewallRuleAction.unrecognized,
        _ => switch (entry['action']) {
          'ACCEPT' => FirewallRuleAction.accept,
          'DROP' => FirewallRuleAction.drop,
          'REJECT' => FirewallRuleAction.reject,
          _ => FirewallRuleAction.unrecognized,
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
    final shown = List<FirewallRule>.unmodifiable(sorted.take(maxRows));
    return FirewallRules._(shown, raw.length - shown.length);
  }
}
