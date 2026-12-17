# Check snapshot readiness before creation

Recovery now checks the selected guest before offering snapshot creation.
The review identifies the exact guest and explains that Proxmox determines
which disks/settings can be captured. No QEMU RAM capture is requested.
A snapshot is not a backup.

The dialog requires a current authenticated foreground session and clean
inventory for one exact guest on one unambiguous online node. It reads the
active credential's [effective permissions](https://github.com/proxmox/pve-access-control/blob/7596eb2310938e19cb64b61e1d0544f5eaeab264/src/PVE/API2/AccessControl.pm#L451-L510)
at `/vms/{vmid}` and then the guest's bounded snapshot list. The
[QEMU snapshot API](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L5950-L6105)
and [LXC snapshot API](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC/Snapshot.pm#L15-L154)
distinguish `VM.Snapshot` for creation from `VM.Audit` for list access.
Missing/partial privileges, unavailable/partial lists, and pending or
unreadable snapshot state block approval. No task, reservation, mutation,
or extra read on each keystroke is started by reviewing.

The form follows [Proxmox's snapshot name schema](https://github.com/proxmox/pve-common/blob/master/src/PVE/JSONSchema.pm#L177-L184):
2–40 characters, first character a letter. It refuses reserved names
including QEMU `pending` and LXC `vzdump`, and checks exact-case name
collisions locally using the current list. The dialog does not display
other snapshot names, their descriptions, or raw server errors.

The approval cannot survive cancellation, guest/connection changes, or
inventory/foreground expiry. Final submission rechecks exact identity,
scope, privileges, name and pending state, and live run state. The
existing `snapname`-only POST, UPID checks, per-guest/VMID locking, and
unknown-outcome handling remain intact.

Synthetic tests cover exact GET paths, denied list access, stale and
ambiguous evidence, name constraints, changing guests, and narrow-screen
review. These checks do not establish disk/storage compatibility, backend
capacity, absence of other clients' operations, or recoverability. Live
PVE 8.4/9.2, restricted-token, and physical Android accessibility gates
remain open.
