# Read-only node disk inventory

VirtHelm 0.1.144 adds **Node → Overview → Disks**: the device name, size,
reported use and GPT marker for disks Proxmox lists on that node. Empty or
unrecognized usage is not evidence that a disk is unused or safe to erase.

## Contract

Opening Disks or pressing Reload sends only
`GET /nodes/{node}/disks/list?skipsmart=1&include-partitions=0`.
The route is mounted by
[PVE 8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Nodes.pm#L176-L179)
and [PVE 9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Nodes.pm#L173-L176).
The [pve-storage 8.3.9](https://github.com/proxmox/pve-storage/blob/9aab8f6f52b314fda5e2aceef6472ffd21b7d5b3/src/PVE/API2/Disks.pm#L81-L181)
and [pve-storage 9.1.26](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Disks.pm#L83-L187)
handlers require `Sys.Audit` on the node or on `/`. These options exclude
partition rows and skip SMART probes. The app never calls the separate
SMART endpoint and does not show a disk-health verdict.

The projection can display entries from the first 256 rows, [checks identities](307-fix-node-inventory-identity.md)
across the response within its scan limit, and recognizes only bounded
direct device names, usage labels, sizes and GPT flags. Duplicate identities,
partition rows and invalid paths are dropped and the result is marked
partial. Serial numbers, WWNs, mount or full device paths, and unreviewed
fields are not kept. Denial and malformed responses are distinct from an
empty list. No disk, partitioning, storage, or account settings are changed.

Evidence is tied to the selected online node, current foreground connection
and fresh inventory observation. Scope invalidation clears the list and drops
late replies. No background polling or persistence is added.

Synthetic gateway, parser, and 320 dp / 200% text tests cover scoped access,
read flags, partial and malformed data, and scope redaction. Live
PVE 8.4/9.2 disk inventory and restricted ACL cases, and physical Android
accessibility, remain open.
