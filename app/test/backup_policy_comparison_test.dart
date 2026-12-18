import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_policy_comparison.dart';
import 'package:virthelm/core/backup_schedule.dart';

void main() {
  final read = DateTime.utc(2026, 12, 5);
  final next = read.millisecondsSinceEpoch ~/ 1000 + 100;
  Map<String, Object?> job(
    String id, {
    String? storage = 'shared',
    Object? enabled = true,
    Object? rules,
    int? at,
  }) => {
    'id': id,
    'storage': storage,
    'enabled': enabled,
    'prune-backups': ?rules,
    'next-run': ?at,
  };
  BackupPolicyComparison report(List<Object?> rows) =>
      BackupPolicyComparison.fromSchedules(
        BackupScheduleInventory.fromRows(rows, fetchedAt: read),
      );

  test(
    'compares only enabled jobs with exact named destinations and canonical declared settings',
    () {
      final result = report([
        job('two', rules: {'keep-daily': 0, 'keep-last': 4}, at: next),
        job('one', rules: {'keep-last': 4, 'keep-daily': 0}, at: next),
        job('distinct', rules: {'keep-last': 4}, at: next - 1),
        job('paused', enabled: false, rules: {'keep-all': 1}, at: next),
        job('unclear', enabled: '?', rules: {'keep-all': 1}, at: next),
        job('plain'),
        job('unreadable', rules: {'unknown': 3}),
        job('different', storage: 'Shared', rules: {'keep-all': 1}, at: next),
        job('missing', storage: null, at: next),
        job('malformed', storage: 'directory/path', at: next),
      ]);
      expect(result.groups.map((g) => g.storage), ['Shared', 'shared']);
      expect(result.unassignedJobs, 2);
      final group = result.groups.last;
      expect(group.overrides.length, 2);
      expect(group.overrides['4 last · 0 daily'], ['one', 'two']);
      expect(group.overrides['4 last'], ['distinct']);
      expect(group.noOverride, ['plain']);
      expect(group.unreadable, ['unreadable']);
      expect(group.disabled, ['paused']);
      expect(group.unknownEnabled, ['unclear']);
      expect(group.equalStarts.values, [
        ['one', 'two'],
      ]);
      expect(result.partial, isFalse);
    },
  );
  test('keeps missing, stale and uncomparable estimates out of matches', () {
    final g = report([
      job('now1', at: next - 100),
      job('now2', at: next - 100),
      job('none'),
      job('future', at: next),
      job('tooLate', at: 5102444800),
    ]).groups.single;
    expect(g.equalStarts, isEmpty);
    expect(g.withoutFutureEstimate, 4);
  });
  test(
    'partial coverage and disputed identities cannot become comparison inputs',
    () {
      final rows = <Object?>[
        job('dupe', rules: {'keep-all': 1}),
        job('real', rules: {'keep-last': 3}),
        null,
      ];
      while (rows.length < BackupScheduleInventory.maxRows) {
        rows.add(job('noname-${rows.length}', storage: null));
      }
      rows.add(job('dupe'));
      final comparison = report(rows);
      expect(comparison.partial, isTrue);
      expect(comparison.groups.single.overrides.values, [
        ['real'],
      ]);
      final refused = report(List.filled(2049, job('repeated')));
      expect(refused.partial, isTrue);
      expect(refused.groups, isEmpty);
    },
  );
}
