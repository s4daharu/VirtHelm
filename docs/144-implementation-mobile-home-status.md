# Mobile Home inventory status

VirtHelm 0.1.101 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Home uses one observation card for live, refreshing, partial, last-observed,
cached inventory, and counts-only states. Infrastructure counts appear
before the incident summary. Workloads in states other than running or
stopped are counted separately in the explanation.

When both offline cache types are available, Home uses the detailed snapshot
for both its age and counts instead of mixing counts from a separate cached
summary with the detailed snapshot's age. The incident summary labels stale
or incomplete coverage and does not interpret an empty list as proof of
healthy resources.

No changes to refresh calls, cache storage, permissions, connection security,
incident evaluation or guest action safeguards.

Local verification on Flutter 3.44.4: 576 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Regressions cover conflicting cached counts and partial/refreshing states
at 320 dp and 200% text. Physical Android, TalkBack and live Proxmox
validation remain separate.
