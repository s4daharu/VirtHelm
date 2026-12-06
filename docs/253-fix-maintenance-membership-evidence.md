# Keep conflicting node reports out of cluster and maintenance evidence

VirtHelm 0.1.210 omits both claimed node identities when a
[cluster status row](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster.pm#L957-L975)
has a conflicting node ID and name. A normal row for either identity
cannot override that conflict. Other readable node observations remain
visible; the maintenance review does not treat an omitted node as
offline.

The responding-node label describes the node that served the API response,
not an availability test. If multiple readable rows claim that role,
the labels are suppressed and the observation marked partial. A truncated
response also cannot establish a single responding node. Quorum still
comes only from the reported cluster row. No request, permission, write
preflight or maintenance operation changes. This is synthetic read-side
evidence, not the live AC-13 validation gate.
