# Compare two backup job inclusion reads

Open **Backup schedules → View included guests** for a job. Choose **Mark
this read**, then use that report's normal reload. **Compare inclusion reads**
shows what Proxmox reported differently in those two reads:

- An exact VM or container appeared in only one read.
- A matching VM or container had different included or excluded volume counts.
- A guest type was unknown or differed, or a matching guest's volume counts
  could not be compared.

A read whose guest list exceeded a limit or omitted unreadable or conflicting
rows cannot establish a comparison. Counts must be complete on both sides.
Equal counts are not evidence that the disks are the same. The guest lists
are filtered by the connection's permissions; a difference does not prove a
configuration edit, a successful backup, or restore readiness.

Marking, comparing, and going Back add no requests. Reload uses the one
existing job-specific inclusion read; there is no background polling. Failed
reads, leaving the job or connection scope, and covering the route clear the
comparison. No comparison, volume identity, or extra evidence is saved or
exported. See [backup job inclusion](163-implementation-backup-job-inclusion.md)
for scope and [identity scan bounds](311-fix-backup-report-scan-coverage.md)
for how rows are checked.
