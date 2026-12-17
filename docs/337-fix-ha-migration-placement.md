# Verify HA migration placement after request acceptance

An existing guarded migration can return a `hamigrate` worker. An `OK`
exit means HA Manager accepted a request, not that it moved the guest.
The [QEMU](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L5527-L5549)
and [LXC](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm#L1786-L1809)
workers call HA Manager, whose
[handler](https://github.com/proxmox/pve-ha-manager/blob/c86bca477f4e10763c470526ca33f8e2d656593b/src/PVE/API2/HA/Resources.pm#L455-L481)
queues a CRM command. It can do this before the
[CLI reports a blocker](https://github.com/proxmox/pve-ha-manager/blob/c86bca477f4e10763c470526ca33f8e2d656593b/src/PVE/CLI/ha_manager.pm#L173-L191),
so a non-OK worker does not establish that nothing was queued.

The app now shows **Checking placement** after a matching HA worker
returns `OK`. It uses the existing bounded post-task inventory refresh,
never an inventory request that was already in flight when the worker
ended. If the current authenticated foreground session remains intact,
the inventory must be fresh and clean, contain exactly one row for the
reviewed VMID, and match the reviewed guest kind and name at the exact,
uniquely online destination. Templates and ambiguous node aliases do not
count. This demonstrates observed placement, not guest health, running
state, service availability, or an immutable guest identity independent
of inventory.

If the worker cannot confirm acceptance, or placement is missing,
ambiguous, unreadable, or from an obsolete session, the result is unknown.
The guest and cluster-wide VMID stay locked in that connection generation.
Verify placement and task history in Proxmox before intentionally
reconnecting; another routine inventory refresh does not silently clear an
uncertain outcome. There is no new HA polling or mutation retry.

Raw task status and recent server history distinguish **Request accepted**
from successful placement, even without a tracked local operation. Task
history filters still classify server worker states. A contradictory
UPID in the [status reply](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Tasks.pm#L485-L514)
is not accepted as evidence. Overlong or malformed submission receipts
cannot bypass placement verification; they use the existing ambiguous
result lockout.

Synthetic tests exercise QEMU and LXC acceptance, exact destination versus
source/missing/duplicate/mismatched records, stale inventory, resumed
foreground/lifecycle, worker errors, receipt/status identity, task
presentation and ordinary migration. No new PVE endpoint or request
option was introduced, and no live Proxmox or physical Android result is
claimed.
