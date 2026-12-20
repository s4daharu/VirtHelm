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
  const PbsPruneRules._(this.fields, this.schedule, this.enableFlag);
  static const notReported = PbsPruneRules._(
    {},
    PbsPruneSchedule.absent,
    PbsPruneEnableFlag.unknown,
  );

  final PbsPruneSchedule schedule;
  final PbsPruneEnableFlag enableFlag;

  // The existing job list combines the flag and the reported expression for
  // its status. Do not advertise a next run from a missing or malformed field.
  PbsPruneScheduling get scheduling => switch (enableFlag) {
    PbsPruneEnableFlag.disabled => PbsPruneScheduling.disabled,
    PbsPruneEnableFlag.unknown => PbsPruneScheduling.unconfirmed,
    _ =>
      schedule == PbsPruneSchedule.configured
          ? PbsPruneScheduling.enabled
          : PbsPruneScheduling.unconfirmed,
  };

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
    return PbsPruneRules._(
      Map.unmodifiable(fields),
      _pruneSchedule(row),
      _pruneEnableFlag(row),
    );
  }
}

enum PbsPruneSchedule {
  absent('Not reported'),
  configured('Reported, not validated'),
  invalid('Could not confirm');

  const PbsPruneSchedule(this.label);
  final String label;
}

enum PbsPruneEnableFlag {
  byDefault('Not disabled (flag omitted; PBS default)'),
  enabled('Not disabled (explicit flag)'),
  disabled('Disabled'),
  unknown('Could not confirm');

  const PbsPruneEnableFlag(this.label);
  final String label;
}

PbsPruneSchedule _pruneSchedule(Map row) {
  if (!row.containsKey('schedule')) return PbsPruneSchedule.absent;
  final value = row['schedule'];
  return value is String &&
          value.isNotEmpty &&
          value.length <= 256 &&
          value == value.trim() &&
          !_jobControlText.hasMatch(value)
      ? PbsPruneSchedule.configured
      : PbsPruneSchedule.invalid;
}

PbsPruneEnableFlag _pruneEnableFlag(Map row) => switch (row['disable']) {
  null when !row.containsKey('disable') => PbsPruneEnableFlag.byDefault,
  false => PbsPruneEnableFlag.enabled,
  true => PbsPruneEnableFlag.disabled,
  _ => PbsPruneEnableFlag.unknown,
};

/// A single, bounded accepted response. No joins by display text or across
/// responses. If the scanner omitted or disputed a row, only existing
/// single-job inspection remains available; no list-completeness claim.
final class PbsPrunePairSource {
  PbsPrunePairSource._(this.jobs, this.incomplete)
    : readAt = DateTime.timestamp();
  final DateTime readAt;
  final Map<String, PbsPruneJob> jobs;
  final bool incomplete;

  factory PbsPrunePairSource(PbsRows<PbsPruneJob> rows) {
    final jobs = <String, PbsPruneJob>{};
    if (!rows.truncated &&
        rows.malformed == 0 &&
        rows.items.length <= pbsMaxVisibleRows) {
      for (final job in rows.items) {
        if (!isPbsJobId(job.id) ||
            _namespace(job.namespace) == null ||
            (job.namespace.isNotEmpty && job.namespace.split('/').length > 7) ||
            jobs.containsKey(job.id)) {
          return PbsPrunePairSource._(const {}, true);
        }
        jobs[job.id] = job;
      }
      return PbsPrunePairSource._(Map.unmodifiable(jobs), false);
    }
    return PbsPrunePairSource._(const {}, true);
  }

  PbsPrunePair? compare(String? first, String? second) {
    if (first == second) return null;
    final a = jobs[first], b = jobs[second];
    return a == null || b == null ? null : PbsPrunePair._(a, b);
  }
}

String pbsPruneReading(PbsPruneRules rules, PbsPruneField field) {
  if (!rules.fields.containsKey(field)) return 'Not reported';
  final value = rules.fields[field];
  if (value == null) return 'Could not confirm';
  if (value == 0) {
    return field == PbsPruneField.depth
        ? '0 (starting namespace only)'
        : 'Reported 0 (outside valid range)';
  }
  return '$value';
}

enum PbsPruneComparison {
  same('Same reported value'),
  different('Different reported values'),
  unknown('Not comparable'),
  differentAnchors('Not compared across different namespace anchors');

  const PbsPruneComparison(this.label);
  final String label;
}

final class PbsPrunePair {
  const PbsPrunePair._(this.first, this.second);
  final PbsPruneJob first, second;

  PbsPruneComparison compareField(PbsPruneField field) {
    final a = first.rules.fields[field], b = second.rules.fields[field];
    if (a == null ||
        b == null ||
        (field != PbsPruneField.depth && (a == 0 || b == 0))) {
      return PbsPruneComparison.unknown;
    }
    if (field == PbsPruneField.depth && first.namespace != second.namespace) {
      return PbsPruneComparison.differentAnchors;
    }
    return a == b ? PbsPruneComparison.same : PbsPruneComparison.different;
  }
}
