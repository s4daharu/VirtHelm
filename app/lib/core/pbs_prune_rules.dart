part of 'pbs_browser.dart';

enum PbsPruneField {
  last('keep-last', 'Last'),
  hourly('keep-hourly', 'Hourly'),
  daily('keep-daily', 'Daily'),
  weekly('keep-weekly', 'Weekly'),
  monthly('keep-monthly', 'Monthly'),
  yearly('keep-yearly', 'Yearly'),
  depth('max-depth', 'Additional namespace levels');

  const PbsPruneField(this.key, this.label);
  final String key;
  final String label;
}

/// Sparse allowlist: absent key = not reported, null = supplied but unreadable.
/// Keep count zero is retained as an explicit out-of-range observation only.
final class PbsPruneRules {
  const PbsPruneRules._(this.fields);
  static const notReported = PbsPruneRules._({});

  final Map<PbsPruneField, int?> fields;

  factory PbsPruneRules.fromRow(Map row, {required String namespace}) {
    final fields = <PbsPruneField, int?>{};
    final nsDepth = namespace.isEmpty ? 0 : namespace.split('/').length;
    for (final field in PbsPruneField.values) {
      if (!row.containsKey(field.key)) continue;
      final value = _boundedPbsInteger(row[field.key]);
      fields[field] =
          field == PbsPruneField.depth && value != null && value > 7 - nsDepth
          ? null
          : value;
    }
    return fields.isEmpty
        ? notReported
        : PbsPruneRules._(Map.unmodifiable(fields));
  }
}
