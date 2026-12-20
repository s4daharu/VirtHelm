# Guest configuration: storage relationships

On a reviewed PVE 8.4 or 9.2 connection, open **Guest → Configuration**,
choose **Load configuration**, then **Review storage relationships**. The
report pairs each supported configuration slot with the exact storage ID
separately reported for that guest's node. It does not open Storage, fetch
content, query other guests, or make any request of its own. The ordinary
configuration read and the storage overview keep their existing behavior.

This is configuration evidence only: the default configuration GET is not a
running/current-only read and may include pending settings. A pool ID does not
prove that the underlying volume exists, belongs to this guest, is attached at
runtime or can be migrated/restored. The report includes no available-space
or capacity claims, paths, volume basenames, config options or operation links.
Nothing is persisted, copied or exported.

## What qualifies

- One exact guest/config observation and complete, still-current foreground
  inventory/storage overview. Repeated or case-aliased nodes or same-node pool
  IDs cannot supply a match. The same pool ID on a **different** node is
  irrelevant. Partial/denied/replaced storage reads cannot produce a report.
- QEMU: bounded canonical IDE/SATA/SCSI/VirtIO slots. LXC: root filesystem
  and canonical numbered mount points. Read the original decoded property
  **before** the ordinary display formatter, and retain only slot and pool.
  For the backing volume, accept a narrow conventional VM disk/subvolume-ID
  subset. Do not interpret a VMID in a volume name as an owner. Reject
  allocation shorthand, dubious identifiers, duplicate volumes, conflicting
  property keys, duplicate LXC mount targets, and unknown options.
- Only narrowly reviewed option values are accepted (size, explicit disk or
  optical media, discard, SCSI/VirtIO IO thread, or LXC mount target and its
  backup flag as applicable). Optical/empty drives, absolute container
  bind/device paths and unused slots are excluded. Unsupported device
  families (including EFI and TPM), over-limit lists, or incomplete
  evidence withhold the review rather than presenting a guessed total.
- Bounds: 256 config keys, 32 recognized device slots, 256 printable ASCII
  characters and 8 properties per inspected device value; 256 nodes and
  4,096 storage overview rows. The ordinary configuration display is unchanged.
- The report expires on reload or loss of its exact scopes, tab/route/owner
  changes (including zero-duration dialog cover/return), lock, backgrounding
  or expiry of the original inventory window. The report needs an observed
  navigator; ordinary configuration remains available without one.
  Refreshing **Configuration** is required to arm a new report. No alternate
  endpoint, retry, action, clipboard, or live host/device test is implied.

## Reviewed source contracts

| Source | PVE 8.4 family | PVE 9.2 family | Evidence used |
| --- | --- | --- | --- |
| qemu-server Drive.pm | [8.4.10](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/QemuServer/Drive.pm#L139-L496) | [9.2.24](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/QemuServer/Drive.pm#L147-L487) | Canonical slot bounds; default file key, volume alias, disk/optical media; bus-specific properties. |
| pve-container LXC/Config.pm | [5.3.6](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/LXC/Config.pm#L324-L359), [mount fields](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/LXC/Config.pm#L884-L937) | [6.1.29](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/LXC/Config.pm#L327-L362), [mount fields](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/LXC/Config.pm#L966-L1019) | Default volume field can denote volume, directory or device; separate mount target. |
| pve-storage volume ID parser | [8.4 window](https://github.com/proxmox/pve-storage/blob/0c6234f0bc9772320786ca7ce5f45018630557de/src/PVE/Storage/Plugin.pm#L377-L384) | [9.2 window](https://github.com/proxmox/pve-storage/blob/f7a34eb9e12da52d6ce8a2379702f7a330fe40aa/src/PVE/Storage/Plugin.pm#L401-L408) | Exact storage-ID component before the colon; no assumption about physical backing. |

See [the existing configuration GET](79-implementation-guest-configuration-read.md)
and [storage logical names](194-implementation-storage-guest-volumes.md).
The focused parser and real Configuration-tab widget suites are
`test/guest_storage_relationships_test.dart` and
`test/guest_storage_relationships_widget_test.dart` under `app/`.
