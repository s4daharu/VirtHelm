# VirtHelm backup comparison, incidents history and offline QEMU viewport

| Change | Source scope |
| --- | --- |
| [Backup comparison completeness and route scope](369-fix-backup-comparison-scan-scope.md) | Existing read-only archive comparison reports uncertain coverage when the scan cap is reached and stops remaining reads once the review is no longer current. |
| [Incidents History Last observed filter](370-implementation-incidents-history-last-observed.md) | Narrow locally saved history by its last observation without changing current incidents or issuing a server request. |
| [QEMU preview Fit and 2× pan](371-validation-qemu-fixture-zoom.md) | Presentation only on the default-off, synthetic debug fixture. No live console or remote input. |

The [release acceptance handoff](278-release-acceptance-handoff.md) still
governs live PVE 8.4/9.2, PBS 4.2, physical Android and independent security
acceptance. This checkpoint did not use any live server or physical device.
The API endpoint index and dependency lockfile are unchanged.

## Local verification

Pinned Flutter 3.44.4 passed formatting, fatal-info analysis and all
1,339 runtime tests with coverage on application tree `682c397bdfac18b55c69478c30ff6be26f63731e`.
All 8 offline console and terminal preview tests passed with the
fixture flag explicitly enabled. All 100 repository tooling tests, the
three native JVM fixture groups, generated Android hardening checks, and
the guest inventory benchmark analysis and smoke test passed.

The sequential local ARM64-only 0.1.294 debug APK passed ZIP, signature,
ABI and compiled-manifest verification. The normal app entrypoint was
used, with preview flags left off. This is not release signing, physical
Android installation, or live server acceptance.
