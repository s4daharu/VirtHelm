# VirtHelm restore checks, saved view search and offline console restart

| Change | Source scope |
| --- | --- |
| [Restore-plan source archive revalidation](373-fix-restore-plan-source-revalidation.md) | Existing read-only checks withhold unconfirmed archive identity and size; destination evidence stays separate. |
| [Saved guest view name search](374-implementation-saved-guest-view-name-search.md) | Narrow the active profile's saved views by display name only, without a request or change to a saved view. |
| [Offline console interruption and restart](375-validation-qemu-fixture-interruption.md) | Exercise interruption and explicit restart with synthetic output in the default-off debug fixture. |

The [release acceptance handoff](278-release-acceptance-handoff.md) still
governs live PVE 8.4/9.2, PBS 4.2, physical Android and independent security
acceptance. This checkpoint did not use any live server or physical device.
The API endpoint index and dependency lockfile are unchanged.

## Local verification

Pinned Flutter 3.44.4 passed formatting, fatal-info analysis and all
1,346 runtime tests with coverage on application tree `bec228f4ca4542cc8012ffee18c254612704e635`.
All 10 offline console and terminal preview tests passed with the
fixture flag explicitly enabled. All 100 repository tooling tests, the
three native JVM fixture groups, generated Android hardening checks, and
the guest inventory benchmark analysis and smoke test passed.

The sequential local ARM64-only 0.1.295 debug APK passed ZIP, signature,
ABI and compiled-manifest verification. The normal app entrypoint was
used, with preview flags left off. This is not release signing, physical
Android installation, or live server acceptance.
