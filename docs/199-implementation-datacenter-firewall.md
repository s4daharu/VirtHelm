# Read-only datacenter firewall settings

VirtHelm 0.1.156 adds **Node → Inspect → Firewall settings → Read datacenter
settings**. This shows the datacenter switch and reported input, output and
forward policies next to, but separate from, the selected node's settings.
The reads are independent, not an atomic snapshot, and show no effective
policy, packet filtering or live enforcement.

The existing node read uses only its original endpoint. The new button
requests `GET /cluster/firewall/options` with the same connection's token.
Both [pve-firewall 5.1.1](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/Cluster.pm)
and [6.0.6](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/Cluster.pm)
check `Sys.Audit` at `/`, distinct from the node privilege path. The
route is registered in [PVE manager 8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Cluster.pm)
and [9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Cluster.pm).
No additional privilege is requested. Datacenter denial or a slow
response does not hide the node settings.

Only explicit integer 0 or 1 is treated as disabled or enabled. A value
above 1 is reported as temporary, not as active or as a countdown;
Proxmox uses that field for temporary enablement. Missing or malformed
fields remain distinct and do not inherit guessed defaults. Policy
values are limited to the declared enum for each field; raw payloads,
timestamps, configuration digests and unrelated fields are not retained.

Both reads are scoped to the current node route, session and inventory.
A disabled or expired route cannot issue a request. Auth loss, connection
change, network loss, inventory refresh and backgrounding discard
obsolete results. No rules, logs, edits, background reads or persistence.

Synthetic coverage exercises exact GET, denial, policy parsing, temporary
state and independent sections at 320 dp / 200% text. Live PVE 8.4/9.2
ACL checks and physical Android/TalkBack acceptance remain open.
