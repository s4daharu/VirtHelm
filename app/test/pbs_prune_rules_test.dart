import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';

PbsPruneJob _job(
  String id,
  String ns, [
  Map<String, Object?> input = const {},
]) => (
  id: id,
  namespace: ns,
  scheduling: PbsPruneScheduling.unconfirmed,
  rules: PbsPruneRules.fromRow(input, namespace: ns),
  report: (
    outcome: PbsJobOutcome.notReported,
    endedAt: null,
    nextAt: null,
    incomplete: false,
  ),
);

void main() {
  test('accepts only the six positive integer keep counts; no defaults', () {
    final fields = PbsPruneRules.fromRow({
      'keep-last': 8,
      'keep-hourly': 0,
      'keep-daily': '4',
      'keep-weekly': 1.5,
      'keep-monthly': null,
      'keep-all': true,
      'comment': 'secret text',
    }, namespace: '').fields;
    expect(fields, {
      PbsPruneField.last: 8,
      PbsPruneField.hourly: 0,
      PbsPruneField.daily: null,
      PbsPruneField.weekly: null,
      PbsPruneField.monthly: null,
    });
    for (final entry in [true, false, -1, 1.0, 9007199254740992, []]) {
      expect(
        PbsPruneRules.fromRow({'keep-yearly': entry}, namespace: '').fields,
        {PbsPruneField.yearly: null},
      );
    }
    expect(
      PbsPruneRules.fromRow({
        for (final field in PbsPruneField.values) field.key: 1,
      }, namespace: '').fields,
      {for (final field in PbsPruneField.values) field: 1},
    );
    expect(() => fields.clear(), throwsUnsupportedError);
  });

  test('namespace depth is bounded separately from positive keep counts', () {
    Map<PbsPruneField, int?> depth(Object? raw, String ns) =>
        PbsPruneRules.fromRow({'max-depth': raw}, namespace: ns).fields;
    expect(depth(7, ''), {PbsPruneField.depth: 7});
    expect(depth(0, 'foo/bar'), {PbsPruneField.depth: 0});
    expect(depth(5, 'foo/bar'), {PbsPruneField.depth: 5});
    expect(depth(6, 'foo/bar'), {PbsPruneField.depth: null});
    expect(depth('0', ''), {PbsPruneField.depth: null});
    expect(depth(null, ''), {PbsPruneField.depth: null});
    expect(PbsPruneRules.fromRow({}, namespace: '').fields, isEmpty);
  });

  test(
    'only explicit valid fields compare; depth requires the same anchor',
    () {
      final first = _job('policy-A', 'team', {
        'keep-last': 3,
        'keep-hourly': 2,
        'keep-daily': 0,
        'keep-monthly': null,
        'max-depth': 0,
        'disable': true,
        'schedule': 'private-expression',
      });
      final second = _job('policy-B', 'other', {
        'keep-last': 3,
        'keep-hourly': 4,
        'keep-daily': 0,
        'keep-weekly': 8,
        'max-depth': 0,
        'disable': false,
        'schedule': 42,
      });
      final mutable = [first, second];
      final source = PbsPrunePairSource(PbsRows(items: mutable));
      mutable.clear();
      expect(source.compare(first.id, first.id), isNull);
      expect(source.compare(first.id, 'policy-b'), isNull);
      expect(source.compare(null, second.id), isNull);
      final pair = source.compare(first.id, second.id)!;
      expect(pair.first.id, first.id);
      expect(pair.second.id, second.id);
      expect(first.rules.enableFlag, PbsPruneEnableFlag.disabled);
      expect(first.rules.schedule, PbsPruneSchedule.configured);
      expect(second.rules.enableFlag, PbsPruneEnableFlag.enabled);
      expect(second.rules.schedule, PbsPruneSchedule.invalid);
      expect(source.compare(second.id, first.id)!.first.id, second.id);
      expect(
        [for (final field in PbsPruneField.values) pair.compareField(field)],
        [
          PbsPruneComparison.same,
          PbsPruneComparison.different,
          PbsPruneComparison.unknown,
          PbsPruneComparison.unknown,
          PbsPruneComparison.unknown,
          PbsPruneComparison.unknown,
          PbsPruneComparison.differentAnchors,
        ],
      );
      expect(
        pbsPruneReading(first.rules, PbsPruneField.monthly),
        'Could not confirm',
      );
      expect(
        pbsPruneReading(second.rules, PbsPruneField.monthly),
        'Not reported',
      );
      final other = _job('policy-C', 'team', {'max-depth': 0});
      expect(other.rules.enableFlag, PbsPruneEnableFlag.byDefault);
      expect(other.rules.schedule, PbsPruneSchedule.absent);
      expect(
        _job('job', '', {'disable': null}).rules.enableFlag,
        PbsPruneEnableFlag.unknown,
      );
      final same = PbsPrunePairSource(PbsRows(items: [first, other]));
      expect(
        same.compare(first.id, other.id)!.compareField(PbsPruneField.depth),
        PbsPruneComparison.same,
      );
      expect(() => source.jobs.clear(), throwsUnsupportedError);
    },
  );

  test(
    'partial, oversized, malformed or duplicate typed reads withhold the pair',
    () {
      final a = _job('job-a', '');
      final b = _job('job-b', 'tenant');
      for (final rows in [
        PbsRows(items: [a, b], truncated: true),
        PbsRows(items: [a, b], malformed: 1),
        PbsRows(items: [a, b, a]),
        PbsRows(items: [a, b, _job(' nope', '')]),
        PbsRows(items: [a, b, _job('job-c', 'bad//tenant')]),
        PbsRows(items: [a, b, _job('job-c', 'a/b/c/d/e/f/g/h')]),
        PbsRows(
          items: List.generate(
            pbsMaxVisibleRows + 1,
            (i) => _job('job-$i', ''),
          ),
        ),
      ]) {
        final source = PbsPrunePairSource(rows);
        expect(source.incomplete, isTrue);
        expect(source.jobs, isEmpty);
        expect(source.compare(a.id, b.id), isNull);
      }
    },
  );
}
