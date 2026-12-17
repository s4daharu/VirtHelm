# Read PBS verification job summaries

Select a datastore in **Browse Backup Server**, then choose **Read
verification jobs**. Each visible row shows its job ID, configured
namespace, last reported outcome and completion time, and the next time
PBS reports. Times are in UTC. Missing or unusable status is not proof
that a job is idle or never ran. A job result describes that job, not
the integrity of any particular snapshot or a tested restore. Snapshot
reports remain separate.

This advances the read-only part of BKP-013. It adds one explicit
`GET /api2/json/admin/verify?store={store}` for a datastore listed by
the current, validated PBS 4.2 session. PBS filters jobs by
`Datastore.Audit` or `Datastore.Verify` on the job's configured namespace
(or the datastore root). VirtHelm requires the exact datastore on every
row and never retries without the store filter or with broader privileges.
An empty list means no jobs were visible to this token, not that none exist.

Rows with unusable job IDs or namespaces are omitted. Duplicate job IDs
are withheld entirely, even when the conflicting copy is malformed or
beyond the displayed rows. The existing 1 MiB payload limit, 4,096-row
scan ceiling and 250-row display ceiling apply. **Show more** and the
filter use only loaded rows. Search by job ID or the displayed namespace,
including **Root namespace**. The view distinguishes a valid empty list
from omitted data and an explicitly denied request.

Reload clears earlier data. Back cancels pending reads, while rejected
credentials, backgrounding or disconnecting clear the session and its
results. The report discards user-provided descriptions, schedule text,
UPIDs and raw status/error strings. It does not start verification,
fetch task logs, inspect backups, edit configuration, persist results,
or poll in the background.

Contract references: the pinned upstream [verification handler and
ACL filtering](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/verify.rs#L22-L83),
[GET/POST route separation](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/verify.rs#L123-L133),
[flattened job schema and namespace ACL path](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/pbs-api-types/src/jobs.rs#L196-L250),
and [scheduler state fields](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/server/jobstate.rs#L282-L311).
The [PBS 4.2 maintenance guide](https://pbs.proxmox.com/docs/maintenance.html#verification)
describes what verify jobs do. These references and synthetic fixtures
do not prove a particular live installation's behavior.

Gateway and 320 dp / 200% text widget fixtures cover the exact HTTPS
GET and version gate, wrong-store and duplicate jobs, bounded evidence,
redaction, empty versus incomplete or denied results, authentication
loss, and late replies after Back. Physical Android and live PBS
4.2 ACL acceptance remain separate.
