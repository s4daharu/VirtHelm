# VirtHelm snapshot scope, tasks and read-only infrastructure checkpoint

| Change | Source scope |
| --- | --- |
| [Snapshot-create review scope](361-fix-snapshot-create-review-scope.md) | After approval, the controller rechecks the originating route and observation before its first verification read. No new route or mutation is added. |
| [PBS visible datastore browsing](362-fix-pbs-content-datastore-scope.md) | Namespace, group, and snapshot reads remain bound to a datastore visible in the current view. No route or mutation was added. |
| [Clear individual Tasks filters](363-implementation-task-filter-removal.md) | Removing one active filter preserves every other filter and performs no network operation. |

The [release acceptance handoff](278-release-acceptance-handoff.md) still
governs live PVE 8.4/9.2, PBS 4.2, physical Android and independent security
acceptance. No live server or physical device was used for this checkpoint.

## Local verification

Pinned Flutter 3.44.4 passed formatting, fatal-info analysis, and all
1,326 runtime tests with coverage on application tree `cf4f794c5ffc118aedb9fded9742c5331364bafc`.
All 6 offline console and terminal preview tests passed with the
fixture flag explicitly enabled. All 100 repository tooling tests, the
three native JVM fixture groups, the generated Android hardening checks,
and the guest inventory benchmark analysis and smoke test passed.

A five-worker attempt was interrupted after a timeout in an existing
health-widget test. The unchanged candidate passed on a three-worker
rerun with the original test timeouts.

The sequential local ARM64-only 0.1.292 debug APK passed ZIP, signature,
ABI and compiled-manifest verification. The app used the normal
entrypoint with preview flags left off. This does not establish a signed
prerelease, physical-device installation, or live server acceptance.
