# Keep ambiguous rows out of recent task history

VirtHelm 0.1.189 checks the identity of each recent task before it
reaches Tasks, incidents or backup evidence. The UPID must contain the
requested node; if the record separately reports a node it must agree.
All copies of a repeated identity in the checked response are omitted;
a conflicting record can no longer supply a success or failure on its own.
Other readable tasks still appear with the existing partial-history warning.

The existing recent-task GET remains scoped to each node and asks for
20 active and archived entries. The client now checks at most those first
20 rows per node rather than trusting a larger response. A duplicate
node request is collapsed locally. No authorization or write path changes.

The [Proxmox task-list source](https://github.com/proxmox/pve-manager/blob/45e358b740691ed1542a1f7c995a4c2abeebd3da/PVE/API2/Tasks.pm)
shows the node route, UPID shape returned by decoding, and the active
and archive sources. A synthetic adapter fixture checks conflicting
statuses, wrong-node rows, malformed peers, a clean neighbor and excess
rows. No live server or physical Android validation was performed.
