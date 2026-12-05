# Read-only Ceph health and capacity

VirtHelm 0.1.128 adds **Home → Cluster status → Ceph status**. This
is an explicit, parameter-free
[`GET /cluster/ceph/status`](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster/Ceph.pm#L322-L346).
Proxmox checks `Sys.Audit` or `Datastore.Audit` on `/`. No ACL is
changed. Opening the parent page does not start a Ceph request.

The [Proxmox status view](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/www/manager6/ceph/Status.js#L498-L545)
uses the Ceph aggregate raw byte counts and per-type object counts. VirtHelm
shows coherent used/total raw bytes, the server's reported health, and
degraded, misplaced and unfound counts separately. These are not summed,
and absent fields are not treated as zero. It does not surface detail
messages, topology, monitor addresses or restart annotations. Raw cluster
capacity is not available space for a particular pool, backup or restore.

Permission denial is distinct from a missing or unavailable Ceph response.
A changed connection, authentication or network scope clears the displayed
observation and prevents late replies from reappearing. No data is persisted
and no pool, daemon, storage or operation authorization is changed.
The automated tests use synthetic data only; Ceph-enabled and Ceph-absent
PVE 8.4/9.2 integration and physical Android checks remain open.
