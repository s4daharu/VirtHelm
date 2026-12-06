# Exclude ambiguous identities from backup reports

VirtHelm 0.1.186 treats a repeated recognizable job ID or guest VMID as
ambiguous even when one of the rows has an unreadable type. Previously that
row could be dropped before duplicate detection, leaving its valid-looking
peer in the backup job list, included-guests report or guests-outside-jobs
report.

Every copy of an ambiguous identity inside the checked response window is
omitted and counted in the existing partial-result warning. An unrelated
valid record is kept; VMIDs represented as numbers and digit strings are
treated as the same identity. The fixed response bounds and truncation warning
are unchanged. A synthetic regression checks both row orders for each report.

This changes parsing of existing read-only responses only. No new API calls,
permissions, backup or restore actions, or archive evidence are added. See
[backup schedules](162-implementation-cluster-backup-schedules.md) for the
existing API contract. Live PVE and physical Android tests were not performed.
