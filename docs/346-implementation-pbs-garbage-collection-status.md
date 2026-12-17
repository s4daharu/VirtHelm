# Read PBS garbage collection status

Select a datastore in **Browse Backup Server**, then choose **Read
garbage collection status**. VirtHelm shows the last outcome it can
interpret, the reported completion time and the next time PBS reports.
Times are in UTC. A missing result does not say GC never ran or is idle,
and a reported next time is not a guarantee. Unknown, inconsistent or
unusable details are identified without displaying server error text.
The view says nothing about backup integrity or recoverability.

This is the garbage-collection status portion of BKP-015. It adds one
foreground GET, `/api2/json/admin/datastore/{store}/gc`, only after
explicit selection from the current PBS 4.2 session's visible datastores.
The reply must name that exact datastore. A denied status read does not
change the browser's permissions or fall back to another datastore or
namespace. Reload replaces the prior report; Back cancels a pending read
and returns to namespaces. Authentication loss or backgrounding clears
the session and its data. The existing HTTPS origin, redirect, version,
credential, size and timeout policies still apply.

VirtHelm does not fetch task logs, retain UPIDs or raw status strings,
start garbage collection, provide prune status or edit retention.
The view does not show prospective savings, reported byte counters or
the configured schedule, and it does not poll or store reports.

Contract references: the upstream [datastore route and audit privilege](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/datastore.rs#L1138-L1209),
[GET/POST route separation](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/datastore.rs#L2216-L2222),
and [serialized response fields](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/pbs-api-types/src/datastore.rs#L1245-L1274).
These source references do not verify any specific live installation.
The [official PBS maintenance guide](https://pbs.proxmox.com/docs/maintenance.html#garbage-collection)
distinguishes viewing status from starting GC.

Synthetic gateway and 320 dp / 200% text widget fixtures cover exact
GET paths and datastore identity, absent and malformed reports, a
denied read, rejected credentials, the version gate, and late replies
after Back or backgrounding. Live PBS 4.2 ACL, trusted CA and physical
Android acceptance remain separate.
