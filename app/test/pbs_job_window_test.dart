import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_job_window.dart';

void main() {
  const start = '2026-12-20 10:30:01', end = '2026-12-20 11:30:01';
  final a = DateTime.utc(2026, 12, 20, 10, 30, 1);
  final b = a.add(const Duration(hours: 1));
  PbsWindowJob job(String id, DateTime? next, [PbsPruneScheduling? state]) =>
      (id: id, nextAt: next, scheduling: state);

  test(
    'one positive explicit UTC window; end is exclusive and maximum seven days',
    () {
      final source = PbsJobWindowSource([
        job('zed', a),
        job('aaa', a),
        job('end', b),
        job('old', a.subtract(const Duration(seconds: 1))),
        job('gap', null),
      ]);
      final result = source.compare(start, end)!;
      expect(result.matches.map((r) => r.id), ['aaa', 'zed']);
      expect(result.outside, 2);
      expect(result.missing, 1);
      for (final (s, e) in [
        (end, start),
        (start, start),
        ('1970-01-01 00:00', '1970-01-01 01:00'),
        ('2026-02-29 00:00', end),
        ('2026-12-20 10:30Z', end),
        (' $start', end),
        (start, '2026-12-27 10:30:02'),
        (start, '$end UTC'),
      ]) {
        expect(source.compare(s, e), isNull, reason: '$s to $e');
      }
      expect(source.compare(start, '2026-12-27 10:30:01'), isNotNull);
    },
  );

  test('disabled and unconfirmed prune dates never become timing evidence', () {
    final source = PbsJobWindowSource([
      job('off', a, PbsPruneScheduling.disabled),
      job('unknown', a, PbsPruneScheduling.unconfirmed),
      job('okay', a, PbsPruneScheduling.enabled),
    ]);
    final result = source.compare(start, end)!;
    expect(result.matches.map((r) => r.id), ['okay']);
    expect(result.disabled, 1);
    expect(result.unconfirmed, 1);
    expect(result.missing, 0);
  });

  test('over-limit or ambiguous identities cannot provide timing evidence', () {
    final source = PbsJobWindowSource([
      job('bad/id', a),
      job('duplicate', a),
      job('duplicate', b),
      job('okay', a),
      job('subsec', a.add(const Duration(microseconds: 5))),
    ]);
    final result = source.compare(start, end)!;
    expect(result.matches.map((r) => r.id), ['okay']);
    expect(result.missing, 1);
    expect(source.omitted, isTrue);
    final large = PbsJobWindowSource(
      List.generate(pbsMaxVisibleRows + 1, (i) => job('job-$i', a)),
    );
    expect(large.compare(start, end)!.matches, isEmpty);
    expect(large.omitted, isTrue);
  });
}
