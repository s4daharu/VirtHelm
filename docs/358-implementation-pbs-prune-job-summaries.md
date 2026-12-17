# Read PBS prune job summaries

In **Browse Backup Server**, select a datastore and choose **Read prune
jobs**. The view displays the visible job IDs and configured namespaces,
whether scheduling is enabled or disabled in the reported configuration,
the last reported result and completion time, and the next time PBS
reports when scheduling is enabled. Times are in UTC. Missing or
unusable information does not imply that no job ran, and a reported
next time is not a guarantee.

PBS omits the false `disable` flag. VirtHelm recognizes a true flag as
disabled and preserves the previous result and completion time. It
never shows a next time for a disabled or unconfirmed schedule. A
malformed flag or unusable schedule field is not evidence that
scheduling is enabled. VirtHelm does not interpret or display the schedule
expression.
This view does not predict what will be deleted or how much storage
might be recovered; [garbage collection status](346-implementation-pbs-garbage-collection-status.md)
is a separate read.

This advances the prune-status portion of BKP-015. The explicit
`GET /api2/json/admin/prune?store={store}` is scoped to a datastore
listed in the current certificate-validated PBS 4.2 session. PBS checks
`Datastore.Audit` or `Datastore.Modify` on the job's configured namespace
(or the datastore root). VirtHelm requires the response's exact store
on every row and does not fall back to a broader request. A valid
empty list means no jobs were visible to this token, not that no jobs
exist. A denied or incomplete result is shown separately.

As with [verification jobs](352-implementation-pbs-verification-job-summaries.md),
job IDs and namespace paths are validated. All copies of conflicting
IDs are withheld, even across the display limit. The scanner and
response remain bounded. Reload clears previous evidence, Back cancels
pending reads, and disconnection, authentication loss or backgrounding
clears the session. No job is started, nothing is deleted, retention
cannot be edited or previewed, and raw task logs, UPIDs, comments,
configuration text and raw results are discarded. The summaries stay in
memory only.

Contract references: pinned upstream [prune status GET and its ACL/filter
logic](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/prune.rs#L21-L86),
[distinct GET/POST routes](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/prune.rs#L119-L130),
and [flattened schema and default flag](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/pbs-api-types/src/jobs.rs#L664-L761).
The [official maintenance guide](https://pbs.proxmox.com/docs/maintenance.html)
distinguishes pruning from garbage collection. These references are not
live patch-level acceptance evidence.

Synthetic gateway and 320 dp / 200% text widget tests cover the scoped
GET, version gate, wrong-store and duplicate jobs, disabled schedules,
status redaction, denial and late replies. Live PBS 4.2 ACL and physical
Android accessibility remain separate checks.
