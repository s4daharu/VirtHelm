# Read-only node clock and time zone

VirtHelm 0.1.161 adds **Node → Inspect → Clock and time zone**.
It shows the node's reported UTC time and time zone, plus the UTC offset
derived from the reported UTC and local values in the same reading. It is
a snapshot, not a ticking clock or a synchronization, drift or NTP check.

Opening the page or pressing Reload sends one parameter-free,
origin-bound `GET /nodes/{node}/time` with no automatic retry.
The [PVE 8.4.22 handler](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Nodes.pm#L1623-L1673)
and [PVE 9.2.26 handler](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Nodes.pm#L1678-L1728)
check `Sys.Audit` on the selected node. Both encode local wall time as
if it were UTC. The app never treats that value as an independent
instant, guesses a time zone or uses the phone's offset as a fallback.
Unrecognized or missing fields do not become defaults.

The result belongs to one exact current online node and the active
foreground inventory and connection. Scope loss clears visible data
and rejects late replies. No background read, persistence, clock sync,
timezone change or host operation is added.

Synthetic coverage checks signed and fractional-hour offsets, malformed
or absent data, exact GET and denial, and 320 dp / 200% text navigation,
including a late reply after network loss. Live PVE 8.4/9.2 ACL and time
field observations, physical Android and TalkBack remain open.
