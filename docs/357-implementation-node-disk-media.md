# Review reported disk media without probing SMART

Open **Node → Inspect → Disks**. The existing inventory now shows
Proxmox's reported type (NVMe, SSD, HDD, USB, or unknown) and nominal
rotation only for an HDD with a valid reported rate. Missing and
unrecognized types are separate; a device name alone does not determine
its type. A local filter is shown when multiple types are present. It
filters the currently displayed list, not the server or omitted rows.

## Reviewed contract

The existing **GET** `/nodes/{node}/disks/list` still sends
`skipsmart=1&include-partitions=0`. It is mounted by
[PVE 8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Nodes.pm#L176-L179)
and [9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Nodes.pm#L173-L176).
Both [pve-storage 8.3.9](https://github.com/proxmox/pve-storage/blob/9aab8f6f52b314fda5e2aceef6472ffd21b7d5b3/src/PVE/API2/Disks.pm#L76-L170)
and [9.1.26](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Disks.pm#L78-L179)
proxy the list to the named node and check `Sys.Audit` on that node or
on `/`. They return Diskmanage's rows. The response item schema does not
enumerate the optional media fields, but both pinned
[8.3.9 Diskmanage](https://github.com/proxmox/pve-storage/blob/9aab8f6f52b314fda5e2aceef6472ffd21b7d5b3/src/PVE/Diskmanage.pm#L545-L587)
and [9.1.26 Diskmanage](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/Diskmanage.pm#L658-L703)
emit `type` and `rpm` separately from the guarded SMART branch. The app
accepts a canonical decimal string or integer for an HDD rate in the
newer [nominal rotation range](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/Diskmanage.pm#L443-L455).
It never shows a zero, reserved, malformed or inferred speed.

There is **no SMART request**. The separate
[8.3.9](https://github.com/proxmox/pve-storage/blob/9aab8f6f52b314fda5e2aceef6472ffd21b7d5b3/src/PVE/Diskmanage.pm#L86-L98)
and [9.1.26](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/Diskmanage.pm#L110-L123)
SMART helpers call the health command without a standby guard. This slice
does not add a probe, disk test, disk action, scheduling, or extra
network request. Reported media and nominal rotation establish neither
current disk speed or power state nor disk health.

## Scope and verification

The existing foreground observation, active token and unique online
node guard remain. Server-relative localhost and placeholder node names
are rejected; malformed peers with the same trimmed node or device
identity cannot make a row appear more certain. The scan still checks
at most 1,024 rows and shows at most 256. Raw type labels, SMART health,
serial numbers, WWNs, full device paths and other private fields are
not retained. Refresh and scope loss clear the filter and result.

Synthetic tests cover bounded media fields, wire flags and direct-node
identity rejection, and the local filter at 320 dp / 200% text without
extra requests. Live PVE ACLs and physical Android/TalkBack are not verified.
