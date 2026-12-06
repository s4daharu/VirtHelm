# Read-only node firewall settings

VirtHelm 0.1.155 adds **Node → Inspect → Firewall settings**. It shows
the reported options for host firewall rules, the nftables backend,
IPv6 Neighbor Discovery, TCP flag filtering and smurf protection. It
does not infer defaults, effective policy, packet filtering or live
enforcement. A missing field says Not reported, and an invalid field
says Unrecognized value without exposing the original data.

Opening the page or pressing Reload uses only
`GET /nodes/{node}/firewall/options`, with the current token. The
[pve-firewall 5.1.1 handler](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/Host.pm)
and [6.0.6 handler](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/Host.pm)
check `Sys.Audit` on `/nodes/{node}`. The route is registered by
[PVE manager 8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Nodes.pm)
and [9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Nodes.pm).
The [older option schema](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/Firewall.pm)
and [newer option schema](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/Firewall.pm)
describe optional flags and differ in some schema defaults. Only
explicit JSON booleans and integral 0/1 are projected.

Only one current online node with a fresh inventory is eligible. Opening
Inspect alone does not read these settings. Refresh, leaving the foreground,
auth loss or a connection change invalidates the route and suppresses
late data. The app neither retains configuration digests or unrelated
fields nor reads rules, logs, guest/cluster settings or service state.
There are no writes, polling or saved data.

Synthetic checks cover exact request and ACL denial, field projection,
late-response rejection and the route at 320 dp / 200% text. Actual node
ACLs, both PVE version families and Android/TalkBack remain unverified.
Rule browsing and any edits remain outside this slice.

See [datacenter firewall settings](199-implementation-datacenter-firewall.md)
for the separate opt-in datacenter read added in 0.1.156.
