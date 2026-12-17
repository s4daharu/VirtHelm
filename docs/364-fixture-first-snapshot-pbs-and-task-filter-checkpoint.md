# VirtHelm snapshot scope, tasks and read-only infrastructure checkpoint

| Change | Source scope |
| --- | --- |
| [Snapshot-create review scope](361-fix-snapshot-create-review-scope.md) | After approval, the controller rechecks the originating route and observation before its first verification read. No new route or mutation is added. |
| [PBS visible datastore browsing](362-fix-pbs-content-datastore-scope.md) | Namespace, group, and snapshot reads remain bound to a datastore visible in the current view. No route or mutation was added. |
| [Clear individual Tasks filters](363-implementation-task-filter-removal.md) | Removing one active filter preserves every other filter and performs no network operation. |

The [release acceptance handoff](278-release-acceptance-handoff.md) still
governs live PVE 8.4/9.2, PBS 4.2, physical Android and independent security
acceptance. No live server or physical device was used for this checkpoint.
