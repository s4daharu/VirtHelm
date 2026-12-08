# Read-only ZFS pools on an individual node

VirtHelm 0.1.131 adds **Nodes → select a node → Overview → ZFS pools**.
Opening or explicitly reloading the screen calls
[`GET /nodes/{node}/disks/zfs`](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Disks/ZFS.pm#L53-L112)
for that exact node. Proxmox checks `Sys.Audit` on `/`; VirtHelm
does not change permissions. An unavailable service or a server denial
is not shown as an empty pool list.

The view requires a uniquely identified online node in fresh, clean
inventory and the same validated connection, auth and network context.
It clears results if that scope becomes invalid and discards late
replies. There is no background polling or cache. The first 256 entries are eligible for display. [Bounded identity checks](307-fix-node-inventory-identity.md)
exclude duplicate names and distinguish a partial list from an unverifiable list.
Health uses known reported states only; inconsistent allocated/total
bytes are unreported. The displayed capacity is raw, not a dataset or
backup eligibility check. Device paths and topology are omitted.

No disks, pools, scrub jobs, storage definitions or operation gates are
changed. Validation uses synthetic fixtures; real PVE 8.4/9.2, absent
and degraded ZFS, ACL variants and physical Android still need testing.
