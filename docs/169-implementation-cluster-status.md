# Read-only cluster status

VirtHelm 0.1.126 adds **Home → Cluster status** on a validated connection.
It uses [Proxmox’s `GET /cluster/status`](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster.pm)
once on opening or explicit reload. The request has no parameters,
and Proxmox checks `Sys.Audit` on the root path. The app does not grant
this privilege or change cluster state.

Quorum is taken from the cluster row, not inferred from visible node
counts or the responding device. With no cluster row, including a
standalone-style response, quorum is unreported. Conflicting cluster
rows cannot establish quorum. The report keeps the server’s configured
membership count separate from readable node entries. Only the first 256
rows are eligible for display; [bounded identity checks](308-fix-cluster-ha-identity.md)
scan the full response when possible and withhold evidence when it cannot be checked. IPs, internal identifiers and subscription levels are not
shown or stored.

The route is scoped to the exact connection, auth and network state;
late and obsolete responses are discarded. The observed quorum is
not used as a write gate or as proof that a migration, restore or host
operation is safe. Existing mutation gates are unchanged.

Synthetic tests cover ACL denial, request shape, malformed and missing
data, and large-text navigation. Real PVE 8.4/9.2 single-node and cluster
fixtures, physical Android and independent release evidence remain open.
