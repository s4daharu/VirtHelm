# Node Inspect workspace

VirtHelm 0.1.147 groups existing node tools under **Node → Inspect**.
Overview keeps status, CPU, memory and uptime together, with one
**Inspect node** shortcut. Metrics remains in the existing tab.

| Group | Read views |
| --- | --- |
| System | [Services](185-implementation-node-services.md), [package versions](189-implementation-node-versions.md), [certificates](186-implementation-node-certificates.md), [maintenance review](175-implementation-node-maintenance-review.md), [clock and time zone](204-implementation-node-clock.md) (added in 0.1.161) |
| Storage | [Disks](187-implementation-node-disks.md), [ZFS pools](174-implementation-zfs-pools.md), [Ceph details](184-implementation-ceph-detail.md) |
| Network | [Network interfaces](188-implementation-node-interfaces.md), [firewall settings](198-implementation-node-firewall.md) (added in 0.1.155) |

Older milestone notes show the entry point used by those releases. The same
read views now start in Inspect. Selecting Inspect or moving between node
tabs does not open a read view or trigger its requests. The existing
**Refresh** button and pull gesture still refresh inventory when used.
The existing node/session checks decide which tools are available; each
selection checks the scope again before navigation. The workspace explains
when the node is no longer current or no tools are available.

At large text sizes Inspect is also in the existing **Node sections** menu.
Focused widget tests open all eight existing routes through Inspect and
verify their request/redaction boundaries. A separate 320 dp / 200% text
test covers the Overview shortcut, no eager reads and an unavailable
connection. The original workspace only moved navigation; it did not add an API, permission or write path. Physical Android
and TalkBack checks remain open.
