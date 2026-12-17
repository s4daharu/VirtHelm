# VirtHelm snapshot review, backup job search and storage filters

| Change | Source scope |
| --- | --- |
| [Snapshot rollback and deletion review](365-fix-snapshot-rollback-delete-review.md) | Before dispatch, confirmation checks the live typed name and the originating route. The existing controller guard and mutation routes are unchanged. |
| [PBS verification and prune job search](366-implementation-pbs-job-namespace-search.md) | Local search matches an already-loaded job's visible namespace as well as its ID. No new request or job action was added. |
| [Storage reported-content filter](367-implementation-storage-reported-content.md) | Filter the visible storage inventory by exact reported content locally, without issuing a request. |

The [release acceptance handoff](278-release-acceptance-handoff.md) still
governs live PVE 8.4/9.2, PBS 4.2, physical Android and independent security
acceptance. This checkpoint did not use any live server or physical device.
The API endpoint index and dependency lockfile are unchanged.

## Local verification

Pinned Flutter 3.44.4 passed formatting, fatal-info analysis, and all
1,331 runtime tests with coverage on application tree `86bd0dcd66d4e6c68d9bd0dd507ca38cfa53c458`.
All 6 offline console and terminal preview tests passed with the
fixture flag explicitly enabled. All 100 repository tooling tests, the
three native JVM fixture groups, the generated Android hardening checks,
and the guest inventory benchmark analysis and smoke test passed.

The sequential local ARM64-only 0.1.293 debug APK passed ZIP, signature,
ABI and compiled-manifest verification. The app used the normal
entrypoint with preview flags left off. This does not establish a signed
prerelease, physical-device installation, or live server acceptance.
