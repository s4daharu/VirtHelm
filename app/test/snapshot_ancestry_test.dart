import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/snapshot_ancestry.dart';

void main() {
  test(
    'snapshot branches are ordered parent-first and current is separate',
    () {
      final tree = SnapshotAncestry.fromInventory(
        const GuestSnapshotInventory(
          snapshots: [
            GuestSnapshot(name: 'current', parent: 'b'),
            GuestSnapshot(name: 'b', parent: 'base'),
            GuestSnapshot(name: 'a-child', parent: 'a'),
            GuestSnapshot(name: 'a', parent: 'base'),
            GuestSnapshot(name: 'base'),
          ],
        ),
      );
      expect(tree.rows.map((row) => row.name), ['base', 'a', 'a-child', 'b']);
      expect(tree.rows.map((row) => row.depth), [0, 1, 2, 1]);
      expect(tree.currentReported, isTrue);
      expect(tree.currentParent, 'b');
      expect(tree.currentIssue, isNull);
      expect(tree.omitted, 0);
    },
  );

  test(
    'missing, ambiguous, unreadable, current and cyclic parents stay unlinked',
    () {
      final tree = SnapshotAncestry.fromInventory(
        GuestSnapshotInventory(
          snapshots: [
            GuestSnapshot.fromApi({
              'name': 'unreadable',
              'parent': [1],
            }),
            const GuestSnapshot(name: 'missing-child', parent: 'missing'),
            const GuestSnapshot(name: 'missing', parent: 'absent'),
            const GuestSnapshot(name: 'duplicate'),
            const GuestSnapshot(name: 'duplicate'),
            const GuestSnapshot(name: 'ambiguous', parent: 'duplicate'),
            const GuestSnapshot(name: 'current-parent', parent: 'current'),
            const GuestSnapshot(name: 'cycle-a', parent: 'cycle-b'),
            const GuestSnapshot(name: 'cycle-b', parent: 'cycle-a'),
            const GuestSnapshot(name: 'cycle-child', parent: 'cycle-a'),
            const GuestSnapshot(name: 'current', parent: 'missing'),
          ],
          malformedRecords: 1,
          truncated: true,
        ),
      );
      final issues = {for (final row in tree.rows) row.name: row.issue};
      expect(tree.rows.every((row) => row.depth == null), isTrue);
      expect(issues['unreadable'], SnapshotLineageIssue.unreadableParent);
      expect(issues['missing-child'], SnapshotLineageIssue.missingParent);
      expect(issues['ambiguous'], SnapshotLineageIssue.ambiguousParent);
      expect(issues['current-parent'], SnapshotLineageIssue.currentAsParent);
      expect(issues['cycle-child'], SnapshotLineageIssue.cycle);
      expect(tree.currentIssue, SnapshotLineageIssue.missingParent);
      expect(tree.omitted, 3);
      expect(tree.truncated, isTrue);
    },
  );

  test(
    'deep ancestry is bounded and conflicting current entries are not resolved',
    () {
      final conflict = SnapshotAncestry.fromInventory(
        const GuestSnapshotInventory(
          snapshots: [
            GuestSnapshot(name: 'current'),
            GuestSnapshot(name: 'current', parent: 'maybe'),
          ],
        ),
      );
      expect(conflict.currentReported, isFalse);
      expect(conflict.currentIssue, SnapshotLineageIssue.ambiguousParent);
      expect(conflict.omitted, 2);
      final deep = SnapshotAncestry.fromInventory(
        GuestSnapshotInventory(
          snapshots: List.generate(
            SnapshotAncestry.maxEntries + 5,
            (i) =>
                GuestSnapshot(name: 'p$i', parent: i > 0 ? 'p${i - 1}' : null),
          ),
        ),
      );
      expect(deep.rows.last.depth, SnapshotAncestry.maxEntries - 1);
      expect(deep.truncated, isTrue);
    },
  );
}
