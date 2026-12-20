part of 'pbs_browser.dart';

/// One local receipt of the limited status fields from a scoped sync list.
/// No remote configuration, job instance identifier, schedule or raw result.
final class PbsSyncObservation {
  const PbsSyncObservation._(
    this.store,
    this.id,
    this.namespace,
    this.direction,
    this.receivedAt,
    this.endedAt,
    this.outcome,
  );
  final String store, id, namespace;
  final PbsSyncDirection direction;
  final DateTime receivedAt, endedAt;
  final PbsJobOutcome outcome;
}

final class PbsSyncComparison {
  const PbsSyncComparison._(this.first, this.second);
  final PbsSyncObservation first, second;
  bool get laterCompletion => second.endedAt.isAfter(first.endedAt);
}

final class PbsSyncRead {
  const PbsSyncRead._(this._jobs);
  final Map<String, PbsSyncObservation> _jobs;

  // Parent rows remain independently browsable. Only this optional
  // comparison requires complete, unambiguous parent identity evidence.
  static bool acceptsStore(Iterable<String> names, String selected) {
    final seen = <String>{};
    var found = false;
    for (final name in names) {
      if (seen.length >= pbsMaxVisibleRows ||
          _safeId(name, 32) == null ||
          !seen.add(name.toLowerCase())) {
        return false;
      }
      if (name == selected) found = true;
    }
    return found;
  }

  static bool _validNamespace(String ns) =>
      _namespace(ns) != null && ns.split('/').length <= 7;

  static bool acceptsNamespaceList(PbsRows<String> parents) {
    if (parents.truncated ||
        parents.malformed != 0 ||
        parents.items.length > pbsMaxVisibleRows) {
      return false;
    }
    final seen = <String>{};
    return parents.items.every(
      (ns) => _validNamespace(ns) && seen.add(ns.toLowerCase()),
    );
  }

  static bool _validStamp(DateTime value) =>
      value.isUtc &&
      value.year <= 9999 &&
      value.millisecondsSinceEpoch > 0 &&
      value.millisecond == 0 &&
      value.microsecond == 0;

  factory PbsSyncRead(
    String store,
    DateTime receivedAt,
    PbsRows<PbsSyncJob> rows,
  ) {
    const unavailable = PbsSyncRead._({});
    if (_safeId(store, 32) == null ||
        !receivedAt.isUtc ||
        receivedAt.microsecondsSinceEpoch <= 0 ||
        receivedAt.year > 9999 ||
        rows.truncated ||
        rows.malformed != 0 ||
        rows.items.length > pbsMaxVisibleRows) {
      return unavailable;
    }
    final jobs = <String, PbsSyncObservation>{};
    final ids = <String>{};
    final namespaces = <String, String>{};
    for (final job in rows.items) {
      // Reject ambiguity before considering individual status fields. PBS
      // identity is exact; a folded alias is never substituted for an ID.
      final ns = job.namespace;
      if (!isPbsJobId(job.id) ||
          !ids.add(job.id.toLowerCase()) ||
          !_validNamespace(ns) ||
          namespaces.putIfAbsent(ns.toLowerCase(), () => ns) != ns) {
        return unavailable;
      }
      final r = job.report, end = r.endedAt, next = r.nextAt;
      if (job.direction == PbsSyncDirection.unconfirmed ||
          r.incomplete ||
          r.outcome == PbsJobOutcome.notReported ||
          r.outcome == PbsJobOutcome.unrecognized ||
          end == null ||
          !_validStamp(end) ||
          end.isAfter(receivedAt) ||
          (next != null && (!_validStamp(next) || !next.isAfter(end)))) {
        continue;
      }
      jobs[job.id] = PbsSyncObservation._(
        store,
        job.id,
        ns,
        job.direction,
        receivedAt,
        end,
        r.outcome,
      );
    }
    return PbsSyncRead._(Map.unmodifiable(jobs));
  }

  PbsSyncObservation? select(String exactId) => _jobs[exactId];

  PbsSyncComparison? compare(PbsSyncObservation first) {
    final second = select(first.id);
    if (second == null ||
        first.store != second.store ||
        first.namespace != second.namespace ||
        first.direction != second.direction ||
        !second.receivedAt.isAfter(first.receivedAt) ||
        second.endedAt.isBefore(first.endedAt) ||
        (first.endedAt == second.endedAt && first.outcome != second.outcome)) {
      return null;
    }
    return PbsSyncComparison._(first, second);
  }
}
