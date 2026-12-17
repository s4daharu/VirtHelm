# Check the selected VM or container before typed approval

The existing QEMU shell and unprivileged LXC create forms now show a
read-only check before asking the operator to type the selected VMID.
Unavailable, incomplete, denied or stale evidence cannot reveal a usable
approval control. The check starts only when opening the review, not on
every keystroke or widget rebuild. Template cloning is unchanged.

## Evidence and scope

- The current connection, clean inventory and exact online destination
  must still match the draft. A visible VMID collision or pending/uncertain
  operation blocks the check locally before calling the server.
- [Effective permissions](https://github.com/proxmox/pve-access-control/blob/7596eb2310938e19cb64b61e1d0544f5eaeab264/src/PVE/API2/AccessControl.pm#L451-L510)
  must be complete for the exact `/vms/{vmid}` path. The app checks the
  existing [QEMU](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L1190-L1210)
  or [LXC](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm#L195-L209)
  workflow's guest privilege checklist. This is not complete authorization
  or a pool-level permission lookup.
- LXC reads the destination's
  [storage inventory](https://github.com/proxmox/pve-storage/blob/master/src/PVE/API2/Storage/Status.pm#L63-L108)
  and only the selected template pool's
  [`vztmpl` content](https://github.com/proxmox/pve-storage/blob/master/src/PVE/API2/Storage/Content.pm#L20-L81).
  It checks the selected exact template, active/enabled `rootdir` target,
  and the relevant storage ACLs. A shared source/destination pool needs
  just one permission read. The existing discovery parsers reject
  ambiguous pool or volume identity.
- [`GET /cluster/nextid?vmid=...`](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster.pm#L997-L1033)
  must return the selected VMID. This is an availability observation,
  not a reservation, capacity check or guarantee that a later create
  will succeed.

Evidence is route-local, bound to the exact normalized draft, inventory,
profile, foreground session, auth and network epochs. A canceled or
obsolete review does not start further staged reads. An active-session
401 invalidates authenticated evidence through the existing recovery path.
Raw server error text never appears in the readiness panel.

The final guarded submission independently checks inventory, permissions,
VMID availability and, for LXC, storage/template evidence. The permission
read must also be complete at that point: later malformed or truncated
reports cannot pass even if a required privilege is present. Typed
confirmation, one-shot payload, task identity, authorization, TLS policy
and ambiguous-outcome handling are otherwise unchanged. No additional
mutation, provisioning option, endpoint or access grant was introduced.

Synthetic adapter/controller and Android-layout widget tests cover the
exact GET sequence, selected-pool scope, denials, changed drafts, role
loss, stale/canceled reads and narrow layouts. Live backend, ACL, capacity,
cross-client races, and physical-device accessibility remain unverified.
