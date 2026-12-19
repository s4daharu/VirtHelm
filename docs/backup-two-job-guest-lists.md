# Compare the guest lists reported for two backup jobs

In **Home → Backup schedules → Compare guest lists**, choose **Read A** for one
job, then **Read B** for a different job. Each button requests only that job’s
existing [inclusion report](163-implementation-backup-job-inclusion.md).
Opening, paging or closing this comparison issues no request. The panel
dates each accepted response in UTC using the device clock. It lists exact VM
or container IDs from both responses, only the first, or only the second.

These are two separately observed, permission-filtered lists, not an atomic
snapshot of a cluster. A shared type and ID does not establish that the same
guest incarnation still exists. An unlisted guest can be hidden by permissions.
The report does not inspect volume membership, mandate an enabled job,
confirm a backup ran, or establish recovery coverage. Disabled jobs can still
report configured guest lists.

Both jobs must come from the same complete, bounded schedule-list read.
Duplicates, case-aliased job keys, malformed or truncated rosters, incomplete
guest lists, unknown types and conflicting VM/CT kinds prevent comparison.
Empty **returned** lists are accepted, but never described as empty protection.
A failed read discards the first side. Reloading schedules, covering or
leaving the route, changing session, or losing foreground/network/access
retires both selections and pending responses. No comparison is stored or
exported. No new endpoints, writes, automatic reads or live acceptance claims.
For two reads of a *single* job, see [Compare inclusion reads](backup-inclusion-comparison.md).
