# Open node workloads only from current inventory

VirtHelm 0.1.260 ties **Browse workloads** and its guest rows to the
foreground authenticated connection, exact node, and inventory that
displayed them. If the inventory is replaced or access is interrupted,
a queued tap does nothing. A new tap from the refreshed list still opens
the current guest. An unavailable observation is not an empty workload list.

The list continues to search and filter locally. It does not request
new inventory, persist workloads, or change guest action permissions.
The existing narrow large-text fixture covers a queued entry tap after a
successful refresh, a guest that moves nodes, and loss of network access.
No new live or physical-device evidence is claimed.
