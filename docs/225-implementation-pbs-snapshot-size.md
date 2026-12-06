# Reported PBS snapshot size

VirtHelm 0.1.182 shows **Reported size** in **Backup Server → Datastore →
Namespace → Backup group → Snapshots** when PBS includes a usable value.
This reads the optional top-level `size` from the existing selected
snapshot response. Zero is valid; missing, invalid, out-of-range or
duplicate evidence is omitted rather than shown as zero or estimated.
The snapshot timestamp and existing verification and protection labels
remain separate.

The [upstream snapshot-list implementation](https://lore.proxmox.com/pbs-devel/20250729093139.316600-3-c.ebner%40proxmox.com/)
describes the size as a total of reported snapshot file sizes.
[PBS deduplicates chunks across snapshots](https://pbs.proxmox.com/docs/technical-overview.html),
so this total does not measure the space a snapshot occupies on the
datastore, space that deleting it would free, or space needed to restore.
The preview does not make any of those estimates.

No new calls, permissions, writes, stored data, or restore operations.
Synthetic checks cover zero, optional and malformed fields, duplicate
and wrong-target rows, and display at 320dp/200% text. Live PBS 4.2 and
physical Android accessibility remain open.
