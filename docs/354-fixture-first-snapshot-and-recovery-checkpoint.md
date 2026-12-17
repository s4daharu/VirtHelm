# VirtHelm snapshot readiness and offline recovery checkpoint

| Change | Verified source boundary |
| --- | --- |
| [Guest firewall summaries](351-implementation-guest-firewall-rule-summaries.md) | Explicit read of one exact current QEMU or LXC guest. Configured directions and actions are separate from rule matches or live enforcement. |
| [PBS verification job summaries](352-implementation-pbs-verification-job-summaries.md) | Read-only listing for one visible datastore. Server-reported job results do not show snapshot coverage or prove a restore. |
| [Snapshot pre-approval readiness](353-implementation-snapshot-create-readiness.md) | Read-only privilege and snapshot-name evidence before review. Final validation remains independent; no new snapshot mutation or RAM capture. |
| [Standalone offline QEMU demo](349-validation-qemu-console-demo.md) | A separate, explicitly enabled debug target using only generated patterns. No live console, server session, or guest input. |
| [Anchored power recovery disk fixture](350-validation-guest-power-anchored-disk-fixture.md) | Local temporary-file commit tests with a separate fake anchor, not production persistence, actual process-death recovery, or bulk submission. |

The [release acceptance handoff](278-release-acceptance-handoff.md) still governs
live PVE 8.4/9.2, PBS 4.2, physical Android and production security acceptance.
No live endpoints were used or device behavior certified by these changes.
