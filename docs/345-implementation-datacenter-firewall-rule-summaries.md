# Review configured Datacenter firewall rule summaries

Open **Node → Inspect → Firewall settings → Read datacenter rules**.
This opt-in read is separate from node rules and from both options
reads. A denied Datacenter list does not clear a current node rule
list or settings. The sections are separate observations, not an
atomic view of firewall configuration.

The Datacenter list shows configured position, direction, action and
enable flag. A security-group reference is named as a reference without
displaying its name or expanding its rules. The shared projection drops
addresses, ports, comments, interfaces, group names, digests, and all
other raw fields. Missing or unknown values do not imply defaults.
Neither list describes matching, effective policy, or live enforcement.

## Reviewed server contract

PVE manager [8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Cluster.pm#L62-L67)
and [9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Cluster.pm#L69-L74)
mount the Datacenter firewall controller. The [5.1.1 route](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/Cluster.pm#L23-L26)
and [6.0.6 route](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/Cluster.pm#L22-L25)
mount ClusterRules at `/cluster/firewall/rules`. Both list handlers
([5.1.1](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/Rules.pm#L79-L122),
[6.0.6](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/Rules.pm#L158-L198))
read configured rows with zero-based integer positions. The endpoint
takes no query parameters, is not proxied to a node, and checks
`Sys.Audit` at `/`
([5.1.1 permission helper](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/Firewall.pm#L1854-L1862),
[6.0.6 permission helper](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/Firewall.pm#L1964-L1972)).
The node list still uses its own node endpoint and ACL. No privileges
are requested or inferred.

## Scope and limits

The Datacenter request makes one authenticated GET with the active
token on the reviewed 8.4 and 9.2 version families. It can start only
from a valid foreground Firewall settings route for a current, unique
online node. The node binds the screen to its originating observation,
but does not determine Datacenter rule contents or authorize the read.
An inventory refresh, backgrounding, auth loss, network loss or any
connection change removes the old section and discards late results.
No polling, retry, writes, persistence or exports are added.

Both lists check up to 1,024 returned rows before showing at most 128,
discard all occurrences of repeated positions, and distinguish partial
or oversized lists from an empty one. Those limits bound projection and
display, not the underlying HTTP payload size.

Tests use synthetic HTTP responses and the real 320 dp / 200% text
screen to check the exact path, no retry, root denial, node-list
independence, and observation or reconnect expiry. Live PVE 8.4/9.2 ACL
acceptance and physical Android/TalkBack remain unverified.
