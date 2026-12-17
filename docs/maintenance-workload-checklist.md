# Draft a node-maintenance workload checklist

Open **Nodes → select a node → Overview → Maintenance review**. The existing
read-only quorum, membership, HA and workload evidence remains separate.
The **Workload checklist** holds a next step for each exact, visible workload:
verify migration separately, coordinate downtime, or investigate first.
Templates are excluded. Unknown or conflicting identities cannot be annotated,
and no visible workloads does not mean that the node is evacuated.

For a migration follow-up, the operator may note another exact node reported
online in both the current inventory snapshot and complete membership evidence.
A nomination is not a recommendation, reservation, placement decision, quorum
check, or authorization. Reported destination memory is shown separately and
does not establish headroom. Missing, partial, denied or conflicting evidence
remains visible. A missing or moved HA service does not imply that a workload
is unmanaged. Per-workload permissions are not checked from this screen.

The checklist and nominations are held only on the open route. Reloading
cluster/HA evidence keeps the next steps but clears nominated destinations.
Closing the screen, changing its connection or expiring its inventory scope
discards the draft. This adds no endpoints, additional reads, persistence,
automatic migration, downtime scheduling, or maintenance execution. Any real
operation still requires its own existing workflow and acceptance gates.
