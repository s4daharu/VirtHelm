# Review a maintenance destination worksheet

Open **Nodes → select a node → Maintenance review**. Record a next step
for individual workloads in the [workload checklist](maintenance-workload-checklist.md),
then use **Open destination worksheet** in the toolbar. Open a group to
see its workloads; Back returns to the groups, then to the checklist.

This worksheet groups only exact visible workloads on the source node:
migration follow-ups by current nominated destination, migration without a
current destination, downtime coordination, investigation, and no next step.
A nomination appears only while the selected destination is reported online
by both the inventory and complete membership evidence. Workloads are counted
once; templates, workloads on other nodes and orphaned notes are not counted.
Ambiguous source workload identities have a separate excluded-row count.
An empty worksheet does not mean the node is evacuated: access can hide guests.

Groups and their workload lists render on demand from the same route-local
inventory and notes. A manual evidence reload clears nominations; scope
expiry or a new connection discards the review. The worksheet itself performs
no reads, writes, export, or persistence. It does not project capacity,
check permissions, certify HA placement, reserve resources or run migrations.

Synthetic model and widget tests cover shared and withdrawn nominations,
unknown and duplicate identities, 320dp at 200% text, Back navigation,
superseded actions, and a lost connection scope. No live server or Android
acceptance is claimed.

## Compare two sets of local notes

With at least one next step recorded, open the worksheet and choose **Mark
current notes as Plan A**. Go back to edit the checklist as Plan B, then reopen
the worksheet and choose **Compare plans**. Each exact visible workload shows
both notes. Moving two nominations in opposite directions still shows two
different notes even if the destination totals are unchanged.

Different and incomplete notes appear first. Neither plan having a note is
separate from the same recorded note. If either plan calls for a migration
follow-up without a current nomination, that row is counted as incomplete,
not as the same note. The comparison excludes ambiguous workload rows and is
unavailable for malformed or over-limit inventory. Access can still hide
workloads; the rows say nothing about fit, capacity, readiness, authorization,
or whether a move can execute.

Plan A is a copy on the current route, not a saved plan or an earlier cluster
reading. Discard it explicitly, or it is cleared when evidence reload starts,
the inventory or connection scope expires, another page covers the route, or
the route closes. The ordinary checklist and its reload behavior are
unchanged. Comparison adds no requests, writes, persistence, or export.
