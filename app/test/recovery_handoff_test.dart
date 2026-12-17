import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/recovery_handoff.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/restore_test_record.dart';

import 'support/recovery_handoff_fixtures.dart';

void main() {
  test(
    'handoff keeps a bounded scoped observation and a separate local report',
    () {
      final result = RecoveryHandoff.fromPreflight(
        plan: handoffPlan(),
        observedAt: handoffObservation,
        now: handoffObservation,
        reportedTest: (
          day: '2026-07-02',
          outcome: RestoreTestOutcome.appPassed,
        ),
      )!;
      expect(result.kind, RecoveryHandoffKind.qemu);
      expect(result.sourceVmid, 101);
      expect(result.targetVmid, 901);
      expect(result.archiveCreatedAt, DateTime.utc(2026, 7, 1, 7));
      expect(result.reportedTest?.outcome, RestoreTestOutcome.appPassed);
      expect(result.observedAt, handoffObservation);
      expect(result.expiresAt, DateTime.utc(2026, 7, 2, 12, 5));
      expect(result.canDisplayAt(handoffObservation), isTrue);
      expect(result.canDisplayAt(result.expiresAt), isFalse);
    },
  );

  test(
    'denied, contradictory or wrong-target evidence cannot yield a handoff',
    () {
      for (final plan in [
        handoffPlan(complete: false),
        handoffPlan(sourceVisible: false),
        handoffPlan(sourceVmBackup: RestoreSourceGrant.denied),
        handoffPlan(sourceStorageAccess: RestoreSourceGrant.notChecked),
        handoffPlan(storageReadComplete: false),
        handoffPlan(canAllocate: false),
        handoffPlan(matchingNode: false),
        handoffPlan(destination: 101),
        handoffPlan(destination: 99),
        handoffPlan(kind: 'unknown'),
        handoffPlan(blockers: ['Private server text']),
      ]) {
        expect(
          RecoveryHandoff.fromPreflight(
            plan: plan,
            observedAt: handoffObservation,
            now: handoffObservation,
            reportedTest: (
              day: '2026-07-02',
              outcome: RestoreTestOutcome.appPassed,
            ),
          ),
          isNull,
        );
      }
    },
  );

  test('an expired or future observation is not revived for handoff', () {
    for (final now in [
      handoffObservation.subtract(const Duration(seconds: 1)),
      handoffObservation.add(const Duration(minutes: 5)),
    ]) {
      expect(
        RecoveryHandoff.fromPreflight(
          plan: handoffPlan(),
          observedAt: handoffObservation,
          now: now,
        ),
        isNull,
      );
    }
  });

  test(
    'unsupported dates never turn a local report into available evidence',
    () {
      final unreliable = RecoveryHandoff.fromPreflight(
        plan: handoffPlan(sourceDate: DateTime.utc(2026, 7, 3), kind: 'lxc'),
        observedAt: handoffObservation,
        now: handoffObservation,
        reportedTest: (day: '2026-07-02', outcome: RestoreTestOutcome.restored),
      )!;
      expect(unreliable.kind, RecoveryHandoffKind.lxc);
      expect(unreliable.archiveCreatedAt, isNull);
      expect(unreliable.reportedTest, isNull);
      for (final invalid in [
        '2026-06-30',
        '2026-07-03',
        '2026-07-02 https://private.example',
      ]) {
        final result = RecoveryHandoff.fromPreflight(
          plan: handoffPlan(),
          observedAt: handoffObservation,
          now: handoffObservation,
          reportedTest: (day: invalid, outcome: RestoreTestOutcome.appPassed),
        )!;
        expect(result.reportedTest, isNull);
      }
    },
  );
}
