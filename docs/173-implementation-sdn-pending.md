# Read-only SDN pending change review

VirtHelm 0.1.130 adds **Home → Cluster status → SDN inventory → Review
pending changes**. The new screen explicitly requests `pending=1` from
the same two GET indexes used by the applied inventory. It does not send
`running=1` together with `pending=1`, fall back to default mode, refresh
the applied page, or apply or discard changes.

The [server projection](https://github.com/proxmox/pve-network/blob/024540f0a61c90d4a39045c1ebbb3e5883a30e84/src/PVE/Network/SDN.pm#L141-L190)
is authoritative for which rows are marked new, changed or deleted.
Unchanged rows are excluded and unrecognized state is partial evidence.
[Proxmox may report a VNet as deleted](https://github.com/proxmox/pve-network/blob/024540f0a61c90d4a39045c1ebbb3e5883a30e84/src/PVE/Network/SDN/Vnets.pm#L255-L280)
if it is moving to a zone the token cannot see. VirtHelm labels that
state as a pending removal or move out of view, not a confirmed deletion.
It does not infer the new zone or display field values, IP addresses,
digests or aliases. Empty lists are scoped to the readable response.

Pending data follows the same [bounded identity checks](306-fix-sdn-inventory-identity.md), exact-session and ACL
failure rules as applied data. An ACL denied list does not invalidate a
separately readable list. Auth, network or connection changes clear both
routes. No write endpoint was added. Tests use synthetic API fixtures;
live PVE 8.4/9.2 ACL compatibility and physical Android remain open.
