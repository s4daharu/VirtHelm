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
