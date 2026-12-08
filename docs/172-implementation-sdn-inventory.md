# Read-only running SDN inventory

VirtHelm 0.1.129 adds **Home → Cluster status → SDN inventory**.
Opening or reloading this view requests
[`GET /cluster/sdn/zones?running=1`](https://github.com/proxmox/pve-network/blob/024540f0a61c90d4a39045c1ebbb3e5883a30e84/src/PVE/API2/Network/SDN/Zones.pm#L211-L307)
and [`GET /cluster/sdn/vnets?running=1`](https://github.com/proxmox/pve-network/blob/024540f0a61c90d4a39045c1ebbb3e5883a30e84/src/PVE/API2/Network/SDN/Vnets.pm#L72-L159).
There is no fallback to pending or default configuration mode.
Proxmox filters each entry by `SDN.Audit` or `SDN.Allocate` at its
corresponding zone or virtual-network path. VirtHelm doesn't change ACLs.

The two lists are not an atomic topology or a reachability check. Each list is
reported separately, since visible virtual networks can reference zones
that the token cannot see or that were not returned in the other response.
A denial or other failure does not hide the other list. An empty list means
only that no readable rows were returned. At most the first 512 rows can
be displayed. [Identity checks](306-fix-sdn-inventory-identity.md) cover
the whole response up to a hard 1,024-row limit; larger lists are withheld.
Duplicate identifiers are excluded and partial projections are marked. Only bounded identifiers and known zone types are displayed.
IP addresses, aliases, digests, firewall rules and pending fields are omitted.

Reads are scoped to the exact validated profile, connection, network, and
authentication state. A changed scope clears both lists and rejects late
responses. No data is cached and no SDN, firewall, or connectivity settings
are changed. Live PVE 8.4/9.2 ACL and mixed running/pending fixtures and physical
Android checks remain open.

In 0.1.133, zones and virtual networks appear independently while the other
read is pending. Applied and pending views use the same behavior; a delayed
or denied list does not hide the other list. Session invalidation still
clears both lists and rejects late responses.
