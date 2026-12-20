# Read PBS sync job status

In **Browse Backup Server**, select a datastore and choose **Read sync jobs**.
The local namespace, direction, last reported result, completion time and
next reported time are shown for each visible job. A pull job copies into
this datastore; a push job copies out. PBS defaults an omitted direction
to pull; an unexpected value is shown as unconfirmed. Times are UTC and
are not guarantees. Missing state does not mean a job never ran. A completed sync job is not proof that a particular
snapshot was copied, verified, or can be restored.

This is one deliberate read from the existing session:
`GET /api2/json/admin/sync?store={store}&sync-direction=all`. PBS otherwise
lists only pull jobs by default. The store must be visible in the current
TLS-validated PBS 4.2 session. Each row must match that exact store.
The server filters by audit access on the job's local namespace and
the relevant counterpart. For pulls that means Remote.Audit on the
remote, or Datastore.Audit on the other local store. For pushes PBS checks
Remote.Audit on the remote target path. An empty result
means no jobs were visible to this token, not that none exist. Denied,
incomplete and empty reads are distinguished. No broader query is retried.

Job identity, local namespace and reported status use the same bounded
parser as the [verification job view](352-implementation-pbs-verification-job-summaries.md).
Duplicate job IDs are withheld, including conflicts in the omitted tail.
Filtering by job ID, local namespace or reported outcome uses loaded rows
only. Disconnecting or backgrounding clears results; late reads cannot
repopulate a closed view. Remote names, addresses, stores, namespaces,
auth IDs, key identifiers, UPIDs, schedule expressions and raw results
are not displayed or retained in the report. No remote config read,
job execution, data transfer, persistence, or job change is implemented.

Contract: upstream PBS 4.2.8-1 source tree at
`78f77d53718b351bebacfa4f56f85134616e0b02`:
[release changelog](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/debian/changelog#L1),
[List implementation and exact datastore/direction filters](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/api2/admin/sync.rs#L25-L125),
[flattened schema and local/remote namespace distinction](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/src/jobs.rs#L695-L781),
[scheduler status availability](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/server/jobstate.rs#L342-L404),
and [direction-specific read checks](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/api2/config/sync.rs#L21-L57).
See also the official [sync configuration defaults](https://pbs.proxmox.com/docs/configuration-files.html#sync-cfg),
[sync direction guide](https://pbs.proxmox.com/docs/managing-remotes.html#sync-direction-push),
and [access control](https://pbs.proxmox.com/docs/user-management.html).
Source and local fixtures are not live patch-level acceptance.

### Follow one row across a Reload

Under a visible job, **Follow on next Reload** marks that row without
contacting PBS. Use the existing **Reload** once to compare the two reads.
If you used **Show more**, that reload keeps the same page depth; a row
that moves outside the shown results is not compared. The panel dates
each local receipt and separately shows the completion
time and outcome PBS reported. A later completion time is not a run
count; the same time is not proof nothing happened between reads.
Matching job ID, configured local namespace and direction do not establish
continuity of a particular job instance, health, lag or copied backups.
The configured namespace is not a check that the namespace exists.

Incomplete lists, ambiguous identities, unusable selected rows, missing
or changed scope, reversed or future completion times, or conflicting
reported outcome categories for the same completion cannot produce a
comparison. Denial removes the earlier evidence. A further reload, changed filter, leaving
the view, route cover, backgrounding or disconnecting clears the choice
and result. There is no polling, storage or extra request.
