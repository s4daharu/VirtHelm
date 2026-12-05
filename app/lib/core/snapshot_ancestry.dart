import 'models.dart';

enum SnapshotLineageIssue {
  unreadableParent,
  missingParent,
  ambiguousParent,
  currentAsParent,
  cycle,
}

final class SnapshotLineageRow {
  const SnapshotLineageRow({
    required this.name,
    required this.parent,
    required this.depth,
    required this.issue,
  });

  final String name;
  final String? parent;
  final int? depth;
  final SnapshotLineageIssue? issue;
}

final class SnapshotAncestry {
  const SnapshotAncestry._({
    required this.rows,
    required this.currentReported,
    required this.currentParent,
    required this.currentIssue,
    required this.omitted,
    required this.truncated,
  });

  static const maxEntries = 500;
  static final _unsafeCharacters = RegExp(r'[\x00-\x1f\x7f]');

  final List<SnapshotLineageRow> rows;
  final bool currentReported;
  final String? currentParent;
  final SnapshotLineageIssue? currentIssue;
  final int omitted;
  final bool truncated;

  static String? _identity(String? value) {
    final normalized = value?.trim();
    return normalized == null ||
            normalized.isEmpty ||
            normalized.length > 200 ||
            _unsafeCharacters.hasMatch(normalized)
        ? null
        : normalized;
  }

  factory SnapshotAncestry.fromInventory(GuestSnapshotInventory inventory) {
    final entries = <String, GuestSnapshot>{};
    final ambiguous = <String>{};
    var omitted = inventory.malformedRecords;
    for (final snapshot in inventory.snapshots.take(maxEntries)) {
      final name = _identity(snapshot.name);
      if (name == null || ambiguous.contains(name)) {
        omitted++;
      } else if (entries.remove(name) != null) {
        ambiguous.add(name);
        omitted += 2;
      } else {
        entries[name] = snapshot;
      }
    }

    final current = entries.remove('current');
    final names = entries.keys.toList()..sort();
    final resolved = <String, SnapshotLineageRow>{};
    SnapshotLineageIssue? directIssue(GuestSnapshot snapshot, String? parent) {
      if (snapshot.parentUnreadable ||
          (snapshot.parent != null && parent == null)) {
        return SnapshotLineageIssue.unreadableParent;
      }
      if (parent == null) return null;
      if (parent == 'current') return SnapshotLineageIssue.currentAsParent;
      if (ambiguous.contains(parent)) {
        return SnapshotLineageIssue.ambiguousParent;
      }
      if (!entries.containsKey(parent)) {
        return SnapshotLineageIssue.missingParent;
      }
      return null;
    }

    for (final name in names) {
      if (resolved.containsKey(name)) continue;
      final path = <String>[];
      final visited = <String>{};
      int? depth;
      SnapshotLineageIssue? issue;
      var cursor = name;
      while (true) {
        if (resolved[cursor] case final earlier?) {
          depth = earlier.depth;
          issue = earlier.issue;
          break;
        }
        if (!visited.add(cursor)) {
          issue = SnapshotLineageIssue.cycle;
          break;
        }
        path.add(cursor);
        final snapshot = entries[cursor]!;
        final parent = _identity(snapshot.parent);
        issue = directIssue(snapshot, parent);
        if (issue != null) break;
        if (parent == null) {
          depth = -1;
          break;
        }
        cursor = parent;
      }
      for (final snapshotName in path.reversed) {
        if (depth != null) depth++;
        resolved[snapshotName] = SnapshotLineageRow(
          name: snapshotName,
          parent: _identity(entries[snapshotName]!.parent),
          depth: depth,
          issue: issue,
        );
      }
    }

    final roots = <SnapshotLineageRow>[];
    final unlinked = <SnapshotLineageRow>[];
    final children = <String, List<SnapshotLineageRow>>{};
    for (final name in names) {
      final row = resolved[name]!;
      if (row.depth == null) {
        unlinked.add(row);
      } else if (row.parent case final parent?) {
        children.putIfAbsent(parent, () => []).add(row);
      } else {
        roots.add(row);
      }
    }
    final pending = roots.reversed.toList();
    final ordered = <SnapshotLineageRow>[];
    while (pending.isNotEmpty) {
      final row = pending.removeLast();
      ordered.add(row);
      final descendants = children[row.name];
      if (descendants != null) pending.addAll(descendants.reversed);
    }

    final currentParent = _identity(current?.parent);
    final currentIssue = current == null
        ? (ambiguous.contains('current')
              ? SnapshotLineageIssue.ambiguousParent
              : null)
        : directIssue(current, currentParent) ?? resolved[currentParent]?.issue;
    return SnapshotAncestry._(
      rows: List.unmodifiable([...ordered, ...unlinked]),
      currentReported: current != null,
      currentParent: currentParent,
      currentIssue: currentIssue,
      omitted: omitted,
      truncated: inventory.truncated || inventory.snapshots.length > maxEntries,
    );
  }
}
