# Read-only cluster backup schedules

VirtHelm 0.1.119 adds **Home → Backup schedules** for the current validated
connection. The directory shows job ID, enabled state, the calendar
expression, the server's next-run estimate if reported, node restriction,
destination storage, target selection type, and the job's explicit
retention override when readable. The list is cluster-wide; it does not
claim that a job applies to a particular guest or that any archive was
created, verified, or restored.

The [Proxmox cluster router](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster.pm)
mounts the [schedule index](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Backup.pm)
at `GET /cluster/backup`. The index takes no parameters and requires
`Sys.Audit` on `/`. The mobile view neither changes permissions nor calls
create, update, run, prune or restore endpoints. Insufficient permission
is distinct from an empty list.

Reads occur only on opening or explicitly reloading the page. The result
belongs to the exact profile, connection generation, network and auth
state, and saved configuration. Leaving that context clears the route's
data; nothing is saved or exported. Only allowlisted fields are shown.
The parser checks up to 128 rows, reports malformed or duplicate entries,
and does not interpret calendar expressions or guess storage retention.

Synthetic fixtures cover request method/path, permissions, unknown and
partial data, no passive polling, late results and large text. The
PVE 8.4/9.2 live ACL/schema matrix and Android TalkBack remain open.
