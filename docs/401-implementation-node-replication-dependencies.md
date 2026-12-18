# Review replication dependencies before node maintenance

From **Nodes → select a node → Maintenance review → Review replication
dependencies**, inspect how visible jobs refer to that node. Opening maintenance
alone does not read replication. Opening the dependency review or choosing
Reload explicitly requests the existing [replication configuration list](399-implementation-replication-configuration.md);
neither entry nor reload fetches extra inventory, per-node status or guest
details. It does not run jobs or enter maintenance.

The list groups jobs whose exact guest was observed on the selected node,
jobs whose configured target exactly names it, and jobs with both relationships.
Each displayed job appears once. The two observations are independent: the
stored replication source marker is never substituted for inventory placement.
Disable and removal flags remain configuration evidence, not a run result.
For target matches with no usable guest row, the location is not established.
A noncanonical target such as `localhost` cannot establish a different node.
Other jobs whose relationship cannot be resolved are counted without exposing
unrelated identities. Exact unrelated rows are not listed.

The selected node must remain uniquely identifiable in the same fresh
inventory and foreground connection. A configuration read reflects only jobs
visible under the caller's per-guest VM.Audit access, as documented for
[PVE 8.4.1](https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/PVE/API2/ReplicationConfig.pm#L15-L54)
and [PVE 9.2.0](https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2/ReplicationConfig.pm#L29-L69).
Ambiguous node aliases, duplicate VMIDs, templates and absent guest locations
do not establish placement. If inventory was malformed or exceeds 10,000
guests, all placement claims are withheld; an exact configured target can
still be shown when the review has a valid scope. At most 1,024 node rows
are considered. The configuration list's existing limits and partial-read
messages continue to apply. Expiring or replacing the inventory, covering
the route, or changing connections prevents late data from reappearing.
Both replication entry points retire their observation on route coverage,
even when the covering page is removed before the next rendered frame.

An empty result is not evidence that maintenance is safe. The app cannot tell
whether a replica exists, is current, or can be recovered. The review neither
persists observations nor changes permissions. Synthetic tests exercise exact
and unresolved matches, reachability, large text, ACL denial and stale results.
Live PVE and physical Android acceptance remain separate.
