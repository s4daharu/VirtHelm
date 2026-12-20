part of 'pbs_browser.dart';

typedef PbsSnapshotCounts = ({int groupReported, int returnedRows});

/// Carries count-specific provenance without changing the permissive
/// browse rows or their presentation. A missing echo is permitted by
/// the existing scoped GET, while an explicitly contradictory echo is not.
final class PbsGroupRows extends PbsRows<PbsGroup> {
  const PbsGroupRows({
    required super.items,
    required this.countScopeUsable,
    required this.store,
    required this.namespace,
    super.malformed,
    super.truncated,
  });

  final bool countScopeUsable;
  final String store, namespace;
}

/// One selected group's count, bound to its accepted parent response.
/// The caller owns the foreground receipt and may use this only for the
/// first child read initiated by opening that exact group.
final class PbsGroupCountSource {
  const PbsGroupCountSource._(
    this._store,
    this._namespaceName,
    this._group,
    this._count,
  );

  final String _store, _namespaceName;
  final PbsGroup _group;
  final int _count;

  static PbsGroupCountSource? capture(
    PbsRows<PbsGroup> rows, {
    required String store,
    required String namespace,
    required PbsGroup group,
  }) {
    final count = _boundedPbsInteger(group.count);
    if (count == null ||
        rows is! PbsGroupRows ||
        !rows.countScopeUsable ||
        rows.store != store ||
        rows.namespace != namespace ||
        _safeId(store, 32) == null ||
        _namespace(namespace) == null ||
        rows.malformed != 0 ||
        rows.truncated ||
        rows.items.length > pbsMaxVisibleRows) {
      return null;
    }
    final seen = <(String, String)>{};
    var matched = false;
    for (final row in rows.items) {
      if (!_backupTypes.contains(row.type) ||
          _safeId(row.id, 128) == null ||
          !seen.add((row.type, row.id))) {
        return null;
      }
      if (row == group) matched = true;
    }
    return matched
        ? PbsGroupCountSource._(store, namespace, group, count)
        : null;
  }

  PbsSnapshotCounts? compareChild(
    PbsSnapshotRows rows, {
    required String store,
    required String namespace,
    required PbsGroup group,
  }) {
    if (store != _store ||
        namespace != _namespaceName ||
        group != _group ||
        rows.malformed != 0 ||
        rows.truncated ||
        rows.disputedEpochMicros.isNotEmpty ||
        rows.items.length > pbsMaxVisibleRows) {
      return null;
    }
    final times = <DateTime>{};
    for (final row in rows.items) {
      final stamp = row.time;
      if (!stamp.isUtc ||
          stamp.year < 1970 ||
          stamp.year > 9999 ||
          stamp.millisecond != 0 ||
          stamp.microsecond != 0 ||
          !times.add(stamp)) {
        return null;
      }
    }
    return (groupReported: _count, returnedRows: times.length);
  }
}
