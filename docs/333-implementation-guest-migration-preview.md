# Check migration before asking for the source VMID

After a destination is selected, the guest review reads the active token's
[effective permissions](https://github.com/proxmox/pve-access-control/blob/master/src/PVE/API2/AccessControl.pm#L454-L513)
on the exact `/vms/{vmid}` path. Only a complete `VM.Migrate` result permits
the second GET to `/nodes/{node}/{kind}/{vmid}/migrate?target={destination}`.
Both reads go through the existing gateway. The preview has no POST, task,
reservation, persistence or automatic refresh.

## Contract and version boundary

- [QEMU 8.4.10](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu.pm#L4773-L4947)
  and [9.2.24](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L5177-L5428)
  provide `running`, `allowed_nodes`, `local_disks` and `local_resources`.
  An empty object under `not_allowed_nodes` can accompany an allowed node.
  A populated entry vetoes the target even if the allow list disagrees.
- [LXC 6.1.29 (PVE 9.2)](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm#L1563-L1711)
  uses `allowed-nodes` and `not-allowed-nodes`. It does not provide the QEMU
  local-resource checks. A running container still requires restart downtime.
- [LXC 5.3.6 (PVE 8.4)](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/API2/LXC.pm#L1352-L1487)
  registers **POST only** for this route. The older [synthetic fixture](298-validation-migration-wire-acceptance.md)
  simulated a GET that this source does not provide. The app now explains
  the limitation and makes no migration request. Only the reviewed families
  above are enabled. Missing or unrecognized versions fail closed.

## Evidence, not approval

Missing evidence, changed running state, a refused target, QEMU local disks
or host resources, and reported dependent HA guests prevent confirmation.
The latter can move with the selected guest, outside single-guest consent.
Only counts and fixed reason labels are displayed, not resource identifiers
or raw server errors. A pass does not guarantee HA eligibility, network or
storage compatibility, final authorization, uninterrupted service or success.

The foreground read is bound to the profile, connection and authentication
epochs, network, unchanged clean inventory, exact guest and online destination.
Canceling does not submit. A covered or expired review cannot regain approval.
After typed confirmation, [the guarded workflow](86-implementation-guest-migration.md)
still reserves the guest and VMID, reads fresh inventory, permissions, migration
conditions and live status, then submits at most once. The same blocker policy
is applied again. Both permission reads require a complete exact-path report.
The live inventory must still contain one VMID with the reviewed kind, node,
name and state, plus unique online source and destination nodes. A session
or configuration change during these checks prevents submission.
The POST payload, TLS policy, UPID validation, unknown-outcome
lockout and reconciliation are unchanged.

## Open safety gate: HA request acceptance is not placement

The [QEMU worker](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L5527-L5549)
and [LXC worker](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm#L1786-L1809)
can return a `hamigrate` task that calls HA Manager. Its
[migration handler](https://github.com/proxmox/pve-ha-manager/blob/c86bca477f4e10763c470526ca33f8e2d656593b/src/PVE/API2/HA/Resources.pm#L455-L481)
queues a cluster resource manager command. A successful worker exit therefore
proves request acceptance, **not** that the guest reached the destination.
The current task tracker reports the worker outcome and can release the lock
after a clean refresh even if the source is still visible. Verify placement
in Proxmox before acting again. This preview adds no HA migration mode.

Next fixture: return `hamigrate` with a successful worker exit before the
guest moves. Distinguish request acceptance from placement throughout task
and incident reporting. Keep guest and VMID actions blocked for source-only,
missing, duplicate or mismatched rows. Require a clean post-terminal inventory
with the exact guest on the selected destination before clearing that hold.

## Verification boundary

Synthetic parser, controller, wire-adapter and guest-route tests cover allowed
and conflicting targets, lifecycle and ACL loss, cancellation, version gating,
HA and local-resource blockers, large text and changed final evidence.
Live disposable PVE tests, mixed-version clusters, real HA and restricted
tokens, and physical Android accessibility and lifecycle checks remain open.
