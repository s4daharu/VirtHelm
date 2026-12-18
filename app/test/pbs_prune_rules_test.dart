import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';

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
}
