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
