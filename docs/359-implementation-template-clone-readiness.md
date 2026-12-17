# Check a full template clone before typed approval

The existing same-node full-clone form now shows check results before
asking for the destination VMID. An unfinished, denied or obsolete
check cannot expose an approval action. No network reads start on
keystrokes, and closing the review prevents further staged reads.

The foreground check is bound to one clean inventory, exact source
template and online node, destination VMID and normalized name, and
the current profile, authentication, network and connection generation.
A visible VMID collision, ambiguous source node, or pending or uncertain
source/destination task blocks readiness locally. No guest, VMID or task
is reserved by this check.

The review uses existing GETs only:

1. [Effective privileges](https://github.com/proxmox/pve-access-control/blob/7596eb2310938e19cb64b61e1d0544f5eaeab264/src/PVE/API2/AccessControl.pm#L451-L510)
   for `/vms/{source}`: a complete exact-path result showing `VM.Clone`.
2. Effective privileges for `/vms/{destination}`: a complete exact-path
   result showing `VM.Allocate`.
3. [`/cluster/nextid?vmid={destination}`](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster.pm#L997-L1033)
   must echo the requested available VMID. This is not a reservation.

QEMU ([8.4](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu.pm#L3947-L3974),
[9.2](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L4319-L4344))
and LXC ([8.4](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/API2/LXC.pm#L1607-L1637),
[9.2](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm#L1960-L1984))
also enforce relevant datastore and networking permissions. This review does
not predict storage placement, capacity, network availability, or server
authorization beyond the observed grants.

After typed approval, the existing guarded submit still rechecks a fresh
inventory and issues the same one-shot full-clone request. It now rejects
ambiguous or changed template identity and source-node state, incomplete
source/destination privileges, and evidence from an obsolete authenticated
foreground session, form, or route. Malformed receipts, strict source-VMID
UPID validation, and uncertain-outcome locks retain their previous behavior.
No clone option, credential, endpoint, or request payload has changed.
An optional VMID suggestion cannot outlive the template observation or
authenticated session. A late clone receipt stays tracked without closing
a different route the operator opened in the meantime.

Synthetic fixtures exercise QEMU and LXC permission paths, a VMID taken
after checking, changed source and connection, canceled reads, and typed
approval in the provisioning dialog. Live PVE 8.4/9.2 backend, ACL and
cross-client race behavior and physical Android accessibility remain open.
