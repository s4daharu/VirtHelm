# Browse guests by reported node

In **Guests**, choose **View by reported node**. The view groups the exact
rows matching the current search, saved view, status, kind, node, tag and
pool filters. Groups contain only matching entries; they do not represent all
nodes or workloads. Templates count as entries and are labeled separately.
A guest with unknown power state can still have a reported node.

Choose a confirmed QEMU guest, LXC guest or template to open its existing
guest detail screen. An exact node name must match one visible node row
without a case/whitespace alias, and the VMID must be unique across the
whole accepted inventory, not just the filtered list. Missing or ambiguous
nodes appear under **Unconfirmed node** without a detail shortcut.
Conflicting typed resource IDs, duplicate VMIDs in a server response, or
other malformed guest records withhold the explorer. An oversized roster
(over 10,000 guest rows or 1,024 node rows) is not partially counted.

Placement is a single foreground inventory observation, not a topology
graph, migration record, HA check or health assessment. Opening it sends
no requests and writes nothing. The selection expires when the inventory,
filters, connection, access or source changes, on coverage by another route,
or at the original inventory deadline. A moved guest is never followed to a
new node from an old selection: reopen Guests and review the new placement.
Normal guest-detail checks and actions remain separate and unchanged.

Synthetic model and Flutter route tests cover exact filtered selection,
real QEMU/LXC navigation, unknown/template/ambiguous identities, stale
callbacks, same-frame route coverage and 320dp / 200% text. No physical
device or live Proxmox acceptance is claimed.
