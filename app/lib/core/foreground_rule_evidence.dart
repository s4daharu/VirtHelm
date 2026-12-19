import 'alert_rules.dart';
import 'incident_node_timeline.dart';
import 'models.dart';

enum RuleSampleDecision {
  missing,
  below,
  pending,
  triggered,
  active,
  retainedMissing,
  cleared,
}

/// One actual engine decision. No evaluation or state transition on lookup.
final class ForegroundRuleEvidence {
  const ForegroundRuleEvidence({
    required this.rule,
    required this.decision,
    required this.at,
    this.fraction,
    this.count,
    this.since,
    this.trigger,
  });

  final ForegroundThresholdAlertRule rule;
  final RuleSampleDecision decision;
  final DateTime at;
  final double? fraction;
  final int? count;
  final DateTime? since, trigger;

  bool matches(ForegroundThresholdAlertRule other) =>
      rule.id == other.id &&
      rule.metric == other.metric &&
      rule.node == other.node &&
      rule.displayName == other.displayName &&
      rule.guestKind == other.guestKind &&
      rule.guestVmid == other.guestVmid &&
      rule.storageId == other.storageId &&
      rule.enabled == other.enabled &&
      rule.thresholdPercent == other.thresholdPercent &&
      rule.severity == other.severity &&
      rule.consecutiveSamples == other.consecutiveSamples &&
      rule.minimumDurationSeconds == other.minimumDurationSeconds &&
      rule.hysteresisPercent == other.hysteresisPercent;

  // Additional corroboration is for the explanation only. Never change
  // whether an existing alert is raised, resolved or retained.
  static bool canAttribute(
    ForegroundThresholdAlertRule rule,
    Inventory inventory,
    List<StoragePool> storage, {
    required bool storageDataCurrent,
  }) {
    if (!rule.enabled ||
        inventory.malformedGuestRecords != 0 ||
        !inventory.haLocationIdentitiesConsistent ||
        !IncidentNodeTimeline.hasExactNode(rule.node, inventory.nodes) ||
        rule.node.toLowerCase() == 'unknown') {
      return false;
    }
    switch (rule.metric) {
      case ForegroundThresholdMetric.nodeCpu:
        return rule.guestKind == null &&
            rule.guestVmid == null &&
            rule.storageId == null;
      case ForegroundThresholdMetric.guestCpu:
        if (rule.storageId != null ||
            !{'qemu', 'lxc'}.contains(rule.guestKind) ||
            rule.guestVmid == null ||
            rule.guestVmid! <= 0 ||
            inventory.guests.length > 10000) {
          return false;
        }
        final matches = inventory.guests
            .where((guest) => guest.vmid == rule.guestVmid)
            .take(2)
            .toList();
        return matches.isEmpty ||
            (matches.length == 1 &&
                matches.single.kind == rule.guestKind &&
                matches.single.node == rule.node &&
                !matches.single.isTemplate);
      case ForegroundThresholdMetric.storageUsage:
        final id = rule.storageId;
        if (rule.guestVmid != null ||
            rule.guestKind != null ||
            id == null ||
            !RegExp(r'^[a-zA-Z][a-zA-Z0-9_.-]{0,119}$').hasMatch(id)) {
          return false;
        }
        if (!storageDataCurrent) return true; // No storage sample was used.
        if (storage.length > 4096) return false;
        final matches = storage
            .where(
              (s) =>
                  s.id.trim().toLowerCase() == id.toLowerCase() &&
                  s.node.trim().toLowerCase() == rule.node.toLowerCase(),
            )
            .take(2)
            .toList();
        return matches.isEmpty ||
            (matches.length == 1 &&
                matches.single.id == id &&
                matches.single.node == rule.node);
    }
  }
}
