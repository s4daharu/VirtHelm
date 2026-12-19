import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/incident_center.dart';
import 'package:virthelm/core/models.dart';

void main() {
  const rule = ForegroundThresholdAlertRule(
    id: 'r',
    metric: ForegroundThresholdMetric.nodeCpu,
    node: 'pve1',
    displayName: 'CPU rule',
    thresholdPercent: 80,
    severity: ForegroundAlertSeverity.warning,
    consecutiveSamples: 2,
    minimumDurationSeconds: 10,
    hysteresisPercent: 5,
  );
  late ForegroundThresholdAlertEngine engine;
  setUp(() => engine = ForegroundThresholdAlertEngine());
  final at = DateTime.utc(2026, 12, 19);
  void sample(
    int sec,
    double? cpu, {
    List<ForegroundThresholdAlertRule> rules = const [rule],
    bool alias = false,
  }) {
    engine.evaluate(
      inventory: Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'online', 'cpu': cpu},
        if (alias)
          {'type': 'node', 'node': 'PVE1', 'status': 'online', 'cpu': .90},
      ], fetchedAt: at.add(Duration(seconds: sec))),
      storages: const [],
      storageDataCurrent: true,
      rules: rules,
    );
  }

  test(
    'explains real pending counts, minimum duration, active hysteresis and clearing',
    () {
      expect(engine.ruleEvidence(rule), isNull);
      sample(0, .80);
      expect(engine.ruleEvidence(rule)?.decision.name, 'pending');
      expect(engine.ruleEvidence(rule)?.count, 1);
      sample(0, .90);
      expect(engine.ruleEvidence(rule)?.count, 1);
      sample(3, .85);
      expect(engine.ruleEvidence(rule)?.count, 2);
      expect(engine.ruleEvidence(rule)?.since, at);
      sample(10, .9);
      expect(engine.ruleEvidence(rule)?.decision.name, 'triggered');
      sample(11, .76);
      expect(engine.ruleEvidence(rule)?.decision.name, 'active');
      sample(12, null);
      expect(engine.ruleEvidence(rule)?.decision.name, 'retainedMissing');
      expect(engine.ruleEvidence(rule)?.fraction, isNull);
      sample(13, .75);
      expect(engine.ruleEvidence(rule)?.decision.name, 'cleared');
      sample(14, .5);
      expect(engine.ruleEvidence(rule)?.decision.name, 'below');
      sample(15, null);
      expect(engine.ruleEvidence(rule)?.decision.name, 'missing');
      expect(engine.incidents, isEmpty);
    },
  );
  test(
    'rule replacement or ambiguity cannot borrow a confirmation or old active trigger',
    () {
      const edited = ForegroundThresholdAlertRule(
        id: 'r',
        metric: ForegroundThresholdMetric.nodeCpu,
        node: 'pve1',
        displayName: 'other',
        thresholdPercent: 91,
        severity: ForegroundAlertSeverity.critical,
      );
      sample(0, .85);
      engine.reconcileRules([edited]);
      expect(engine.ruleEvidence(rule), isNull);
      sample(20, .99, rules: [edited]);
      expect(engine.ruleEvidence(edited), isNull);
      expect(engine.incidents, hasLength(1));
      sample(21, .1, rules: [edited]);
      sample(22, .96, rules: [edited]);
      expect(engine.ruleEvidence(edited)?.decision.name, 'triggered');
      sample(23, .97, rules: [edited], alias: true);
      expect(engine.ruleEvidence(edited), isNull);
      sample(24, .96, rules: [edited]);
      expect(engine.ruleEvidence(edited), isNull);
    },
  );
  test(
    'duplicate IDs, interruptions and clearing never expose stale evidence',
    () {
      sample(0, .81);
      sample(10, .91, rules: [rule, rule.copyWith(enabled: false)]);
      expect(engine.ruleEvidence(rule), isNull);
      engine.clear();
      sample(11, .1);
      expect(engine.ruleEvidence(rule)?.decision.name, 'below');
      engine.interruptSamples();
      expect(engine.ruleEvidence(rule), isNull);
      sample(12, .81);
      expect(engine.ruleEvidence(rule)?.count, 1);
      engine.clear();
      expect(engine.ruleEvidence(rule), isNull);
    },
  );

  test(
    'guest and storage evidence follows the exact resource, with missing storage distinct from healthy',
    () {
      const guest = ForegroundThresholdAlertRule(
        id: 'g',
        metric: ForegroundThresholdMetric.guestCpu,
        node: 'pve1',
        guestKind: 'qemu',
        guestVmid: 108,
        displayName: 'Web',
        thresholdPercent: 90,
        severity: ForegroundAlertSeverity.critical,
      );
      const store = ForegroundThresholdAlertRule(
        id: 's',
        metric: ForegroundThresholdMetric.storageUsage,
        node: 'pve1',
        storageId: 'local',
        displayName: 'Pool',
        thresholdPercent: 90,
        severity: ForegroundAlertSeverity.critical,
      );
      const pool = StoragePool(
        node: 'pve1',
        id: 'local',
        type: 'dir',
        used: 9,
        total: 10,
      );
      void read(
        int seconds, {
        String kind = 'qemu',
        bool partial = false,
        List<StoragePool> pools = const [pool],
        String? rid,
      }) => engine.evaluate(
        inventory: Inventory.fromResources([
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {
            'type': kind,
            'node': 'pve1',
            'vmid': 108,
            'status': 'running',
            'cpu': .9,
            'id': rid ?? '$kind/108',
          },
        ], fetchedAt: at.add(Duration(seconds: seconds))),
        storages: pools,
        rules: [guest, store],
        storageDataCurrent: !partial,
      );
      read(0);
      expect(engine.ruleEvidence(guest)?.fraction, .9);
      expect(engine.ruleEvidence(store)?.decision.name, 'triggered');
      read(1, partial: true);
      expect(engine.ruleEvidence(store)?.decision.name, 'retainedMissing');
      expect(engine.ruleEvidence(store)?.fraction, isNull);
      read(
        2,
        kind: 'lxc',
        pools: [
          pool,
          const StoragePool(
            node: 'pve1',
            id: 'LOCAL',
            type: 'dir',
            used: 1,
            total: 10,
          ),
        ],
      );
      expect(engine.ruleEvidence(guest), isNull);
      expect(engine.ruleEvidence(store), isNull);
      read(3);
      expect(engine.ruleEvidence(guest), isNull);
      expect(engine.ruleEvidence(store), isNull);
      engine.clear();
      read(4, rid: 'qemu/999');
      expect(engine.ruleEvidence(guest), isNull);
      expect(engine.ruleEvidence(store), isNull);
    },
  );
  test(
    'an active rule retains an exactly equal trigger with zero hysteresis until below, and a backward pending read restarts',
    () {
      final fast = rule.copyWith(
        hysteresisPercent: 0,
        minimumDurationSeconds: 0,
        consecutiveSamples: 1,
      );
      sample(0, .8, rules: [fast]);
      sample(1, .8, rules: [fast]);
      expect(engine.ruleEvidence(fast)?.decision.name, 'active');
      sample(2, .7999999, rules: [fast]);
      expect(engine.ruleEvidence(fast)?.decision.name, 'cleared');
      engine.clear();
      sample(20, .81);
      sample(19, .82);
      expect(engine.ruleEvidence(rule)?.count, 1);
      expect(
        engine.ruleEvidence(rule)?.since,
        at.add(const Duration(seconds: 19)),
      );
      sample(29, .85);
      expect(engine.ruleEvidence(rule)?.decision.name, 'triggered');
      sample(28, .82);
      expect(engine.ruleEvidence(rule), isNull);
    },
  );
}
