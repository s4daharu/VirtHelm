# Verify identities in read-only node inventories

The ZFS pools, node disks and node interfaces screens used to check only
the first 256 rows for duplicate names. A conflicting later row could be
missed. That could leave a disputed health reading, disk usage or
interface status visible even though the list was marked partial.

Each screen still limits display to entries in the first 256 rows. The
identity scan now covers the full response up to 1,024 rows and drops
every occurrence of disputed names. A repeated device identifier can
dispute a disk even when the repeated row describes a partition.
Unrelated rows remain visible. A response over that scan limit has
no projected entries and is explicitly labeled too large to verify.
Reported pending network configuration remains independent of interface
rows; activity is still withheld for pending or unclear configuration.

Synthetic tests cover late conflicts, the exact scan limit, untouched
independent rows, and oversized lists. The 320 dp / 200% text ZFS route
also distinguishes an oversized list from a successful empty read and
still drops late results after scope loss. No API, permissions, polling,
mutation, or visibility scope changes. Live Proxmox 8.4/9.2 and physical
Android acceptance remain open.
