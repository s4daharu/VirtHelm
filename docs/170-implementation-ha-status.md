# Read-only high availability status

VirtHelm 0.1.127 adds **Home → Cluster status → High availability**.
The route reads [Proxmox's current HA status](https://github.com/proxmox/pve-ha-manager/blob/c86bca477f4e10763c470526ca33f8e2d656593b/src/PVE/API2/HA/Status.pm#L60-L398)
using parameter-free `GET /cluster/ha/status/current` on opening or manual reload only.
Proxmox checks `Sys.Audit` on `/`; no grants are changed and server ACL denial
is not retried. The app never calls HA manager administration routes.

The display separates the cluster coordinator, local managers, fencing
and the HA service identifiers for VMs and containers. It keeps reported
CRM state separate from the configured requested state; missing or
unrecognized fields do not imply stopped, ignored or healthy. A manager
timestamp is reported as UTC as supplied by the server, not interpreted as
proof of activity. Absent maintenance and fencing fields on older servers
stay unreported. Free-text status, comments, resource configuration and
redundant quorum entries are not displayed or stored. Only the first 512
rows are eligible for display. [Bounded identity checks](308-fix-cluster-ha-identity.md)
exclude contradictory rows; only the exact session can display a response.

The feature does not predict failover, validate fencing, infer guest
visibility or make maintenance safe. HA configuration, rebalancing and
all mutation gates are unchanged. Automated transport and projection tests
cover the request and ACL contract. A 320dp/200% text widget test covers
explicit load, reported/requested state and redaction on network loss.
Physical Android, live PVE 8.4/9.2 HA variants and security/release gates
remain open.

For a separate local comparison with current guest inventory, see [Compare reported HA guest locations](ha-guest-location-review.md).
