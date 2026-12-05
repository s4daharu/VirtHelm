# Read-only node maintenance review

VirtHelm 0.1.132 adds **Nodes → select a node → Overview → Maintenance review**.
It puts three independently sourced observations in one place: fresh
visible workload counts (without templates), reported quorum and exact node
membership, and the exact node's local HA manager request and queue flags.
An empty visible workload count is not evidence that a node has been evacuated.
Missing, partial and denied evidence is not treated as a positive finding.
A reported maintenance request is not an observed state transition.

Opening or explicitly reloading the route reuses the documented
[cluster status](169-implementation-cluster-status.md) and
[HA status](170-implementation-ha-status.md) reads. Inventory status is
displayed separately and is not fetched by the route. A unique exact node in
fresh, clean inventory is required throughout the view; network, connection
and identity invalidations clear the screen and discard late replies. There
are no new endpoints, privileges, background reads or persistent records.

The review does not calculate readiness, predict loss of quorum or guest
placement, or enter/exit maintenance. Live PVE 8.4/9.2 and physical Android
validation, timing and evacuation/recovery plans, and all write gates remain
separate. Synthetic checks cover a narrow large-text layout, an ACL denial,
exact node flags and workload counts, obsolete replies and ambiguous node
identity.
