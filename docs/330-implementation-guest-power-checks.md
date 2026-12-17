# Guest power: check permission and state before acting

**Guests → Review guest power → Review → Check with Proxmox** is an optional
read-only step for GUEST-023 / AC-07. Opening a review still makes no
request. It shows the existing local assessment, including incompatible
states, offline nodes and pending operations. The separate check reads
only the selected workloads with matching local state, one at a time, and
keeps blockers above matches. A check never starts or stops a guest.
The app requires an exact online [node name](https://github.com/proxmox/pve-common/blob/master/src/PVE/JSONSchema.pm#L347)
before either read: display placeholders, local aliases and malformed names
are not targets.

For each eligible target, AppController reuses the existing gateway:

1. [Effective permissions](https://github.com/proxmox/pve-access-control/blob/master/src/PVE/API2/AccessControl.pm)
   at `GET /access/permissions?path=/vms/{vmid}`. A complete result for that
   exact path must list `VM.PowerMgmt`. A propagation flag of zero is valid
   for the requested path. Missing paths, malformed or truncated privileges,
   and denied reads do not support a match and skip the status call.
2. [QEMU](https://github.com/proxmox/qemu-server/blob/master/src/PVE/API2/Qemu.pm)
   or [LXC](https://github.com/proxmox/pve-container/blob/master/src/PVE/API2/LXC/Status.pm)
   at `GET /nodes/{node}/{kind}/{vmid}/status/current`. The returned state
   must be known and unchanged. If the [VM](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/QemuServer.pm#L2356-L2476)
   or [container](https://github.com/proxmox/pve-container/blob/master/src/PVE/LXC.pm#L136-L241)
   status includes a VMID or template flag, each supplied field must be valid
   and agree with the selected guest. The shared parser also rejects such
   conflicts before single-guest submission. Unknown or changed states are
   distinct blockers. A matching status and reported privilege are observations,
   not authorization or assurances about HA, quorum or future state.

The ten-target limit bounds the review to at most twenty logical reads;
normal transport retry limits apply. Editing or leaving the review stops
follow-up reads. A replacement inventory, background transition, connection
change, network loss or authentication loss invalidates the draft. Current
401s revoke access; obsolete observations cannot alter a newer session.
Evidence stays on the route only. Neither existing single-guest submission
guards nor task reconciliation are bypassed.

Socket-free Flutter fixtures exercise the real Dio gateway, exact GET paths
and query strings, mixed QEMU/LXC outcomes, absent/partial ACLs, permission
and status denials, stale authentication, and 320dp/200% text. Run from
`app/` with `flutter test --no-pub test/guest_power_acceptance_test.dart`.

This adds no bulk submission path. Multi-guest execution and post-task
reconciliation, live 8.4/9.2 ACL and HA acceptance, and physical Android
checks remain separate.
