# Bind a full clone reply to the reviewed source template

The clone POST must return a task for the reviewed node and source VMID,
using `qmclone` for QEMU or `vzclone` for LXC. The destination VMID
remains a separate reservation; it is not the task ID field. If the
reply is malformed or mismatched, VirtHelm now reports an unknown
outcome, leaves both reservations in effect and does not poll the
unrelated task or automatically retry the POST.

The reviewed worker arguments agree in both earlier and later upstream
source snapshots: [QEMU, April 2025](https://github.com/proxmox/qemu-server/blob/87b22e3839a3e4c301d1320c92d7690df325d0a7/PVE/API2/Qemu.pm#L4227),
[LXC, April 2025](https://github.com/proxmox/pve-container/blob/7c7bec38fe7de7f2b3e93820d29dea89e921dc5c/src/PVE/API2/LXC.pm#L1905),
[QEMU, November 2026](https://github.com/proxmox/qemu-server/blob/7deb26a2f4d26cbe4ecb489acd8ccb221deced4f/src/PVE/API2/Qemu.pm#L5036),
and [LXC, November 2026](https://github.com/proxmox/pve-container/blob/0f22c4e5371e097243b0c92248889e4cb13caa7d/src/PVE/API2/LXC.pm#L2506).
No clone scope, request fields, permissions or live review gates change.

Socket-free tests cover QEMU and LXC under synthetic 8.4 and 9.2 labels,
the exact permissions and last VMID check, one scoped submission, and
release of a genuine task reservation only after a subsequent inventory
refresh. Wrong node, worker or VMID, malformed task IDs and receive
timeouts create no tracked task and are not replayed. These are not live
Proxmox or physical Android acceptance results.
