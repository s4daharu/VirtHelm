import 'incident_center.dart';
import 'incident_history.dart';

/// Export only filter categories. Never accept search text or arbitrary labels.
class ShiftHistoryFilters {
  const ShiftHistoryFilters({
    required this.period,
    required this.source,
    required this.severity,
    required this.reviewed,
    required this.textFilter,
  });
  final IncidentHistoryPeriod period;
  final CockpitIncidentSource? source;
  final CockpitIncidentSeverity? severity;
  final bool? reviewed;
  final bool textFilter;
}

/// Construct a copy-ready, fixed-field report from the exact visible members.
/// Validate the full input before summarizing: a filtered-out record can still
/// dispute the identity of a displayed record. This is not a health report.
String? buildIncidentShiftHandoff(
  List<IncidentHistoryEntry> all,
  List<IncidentHistoryEntry> shown,
  ShiftHistoryFilters filters,
  DateTime now,
) {
  if (all.length > maxPersistedIncidentHistory ||
      shown.isEmpty ||
      shown.length > all.length) {
    return null;
  }
  final ids = <String>{};
  bool plausible(DateTime t) => t.millisecondsSinceEpoch > 0 && !t.isAfter(now);
  for (final e in all) {
    if (e.occurrenceId.isEmpty ||
        e.occurrenceId.trim() != e.occurrenceId ||
        e.occurrenceId.length > 96 ||
        !ids.add(e.occurrenceId.toLowerCase()) ||
        !plausible(e.firstSeen) ||
        !plausible(e.lastSeen) ||
        e.lastSeen.isBefore(e.firstSeen) ||
        (e.reviewedAt != null &&
            (!plausible(e.reviewedAt!) ||
                e.reviewedAt!.isBefore(e.firstSeen))) ||
        (e.noLongerObservedAt != null &&
            (!plausible(e.noLongerObservedAt!) ||
                e.noLongerObservedAt!.isBefore(e.lastSeen))) ||
        (e.scheduledObservedAt != null && !plausible(e.scheduledObservedAt!))) {
      return null;
    }
  }
  final accepted = Set<IncidentHistoryEntry>.identity()..addAll(all);
  final members = Set<IncidentHistoryEntry>.identity();
  for (final e in shown) {
    if (!accepted.contains(e) ||
        !members.add(e) ||
        !filters.period.includes(e.lastSeen, now: now) ||
        (filters.severity != null && filters.severity != e.severity) ||
        (filters.source != null && filters.source != e.source) ||
        (filters.reviewed != null && filters.reviewed != e.wasReviewed)) {
      return null;
    }
  }

  final reviewed = shown.where((e) => e.wasReviewed).length;
  final left = shown.where((e) => !e.isOpen).length;
  final first = shown
      .map((e) => e.firstSeen)
      .reduce((a, b) => a.isBefore(b) ? a : b);
  final last = shown
      .map((e) => e.lastSeen)
      .reduce((a, b) => a.isAfter(b) ? a : b);
  final source = filters.source;
  final applied = [
    filters.period.label,
    if (source != null) cockpitIncidentSourceLabel(source),
    if (filters.severity != null) filters.severity!.name,
    if (filters.reviewed != null)
      filters.reviewed! ? 'reviewed' : 'not reviewed',
    if (filters.textFilter) 'text filter applied',
  ];
  String utc(DateTime d) => d.toUtc().toIso8601String();
  return [
    'Incident shift handoff · local history',
    'Prepared at ${utc(now)}',
    'Filters (period uses last observation): ${applied.join(' · ')}',
    '${shown.length} of ${all.length} retained occurrences shown.',
    '',
    for (final source in CockpitIncidentSource.values)
      '${cockpitIncidentSourceLabel(source)}: ${shown.where((e) => e.source == source).length}',
    'Critical: ${shown.where((e) => e.severity == CockpitIncidentSeverity.critical).length} · Warning: ${shown.where((e) => e.severity == CockpitIncidentSeverity.warning).length}',
    'Reviewed: $reviewed · Not reviewed: ${shown.length - reviewed}',
    'Last recorded while observed: ${shown.length - left} · No longer observed: $left',
    '',
    'Earliest first observation shown: ${utc(first)}',
    'Latest last observation shown: ${utc(last)}',
    'Local history is limited to $maxPersistedIncidentHistory occurrence summaries for this connection. Saving is best effort; older observations or unsaved records may be absent. Times are observations, not an outage interval. Leaving the observed set is not proof of recovery or a task outcome.',
  ].join('\n');
}
