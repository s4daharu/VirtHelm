# Compare reported backup policies and storage

Both views use data already loaded within the current foreground connection.
They make no new request, do not persist observations, and do not change jobs
or cluster resources.

## Backup destination policies

From **Backup schedules**, open **Compare destination policies**. Enabled
visible jobs that explicitly name the same destination can be compared by
their reported retention overrides and exact reported next-start times.
Disabled jobs or jobs with unknown enablement do not count as enabled. An
unreported override is not treated as proof of an inherited policy. A
matching time is not proof that jobs ran, conflict, or overlap.

This uses the existing [backup schedule read](162-implementation-cluster-backup-schedules.md).
It does not resolve effective retention, infer shared backing or affected
guests, estimate capacity, or predict or perform pruning.

## Storage reports on visible nodes

Open a storage detail and choose **Compare node reports** to compare
individual reports for the selected exact storage ID. Node and row
ambiguity are handled separately from a missing report. A partial read
cannot establish that a storage is absent or not configured. Each node's
reported type, flags, and measurements remain separate.

This uses the existing [storage inventory](140-implementation-mobile-storage-browser.md).
The same ID does not establish common backing, data availability, capacity
across nodes, or migration readiness.

Synthetic verification is separate from live permissions, server compatibility,
and signed-device acceptance. The production operation gates are unchanged.
