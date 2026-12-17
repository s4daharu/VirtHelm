# Review configured node firewall rule summaries

Open **Node → Inspect → Firewall settings → Read node rules**. Node and
datacenter settings remain separate from this explicit read. The result
shows the configured rule position, direction, action, and enable flag.
A security-group reference is labeled as a reference, not expanded.
A missing or unrecognized field never becomes a default. An empty list
means no node rules were returned, not that the node allows all traffic.
Source and destination addresses, ports, interfaces, group names, comments,
digests, and raw rule payloads are not retained by the feature. This is not
a match or enforcement review.

## Reviewed server contract

PVE manager [8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Nodes.pm)
and [9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Nodes.pm)
register the existing node firewall route. The [5.1.1 host handler](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/Host.pm#L15-L18)
and [6.0.6 host handler](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/Host.pm#L14-L17)
mount the host rules. Both list handlers
([5.1.1](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/Rules.pm#L79-L122),
[6.0.6](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/Rules.pm#L158-L198))
proxy **GET** `/nodes/{node}/firewall/rules` to the selected node with no
query parameters. They return configured rules with zero-based integer
positions. The older declared list schema only describes position, but
its code returns copies of the configured rules; the newer schema
declares the returned fields. The [older permission check](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/Firewall.pm#L1854-L1862)
and [newer check](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/Firewall.pm#L1964-L1972)
require `Sys.Audit` on `/nodes/{node}`. The active token is used without
requesting new privileges.

## Scope and limits

Only the reviewed 8.4 and 9.2 version families expose this read, and only
when one online node matches the captured foreground connection and a
fresh, clean inventory. A normal inventory refresh, backgrounding,
connection or network change, or authentication loss invalidates the
old screen and discards late results. There are no background reads,
automatic retries, single-rule requests, writes, or saved/exported data.

The projection checks up to 1,024 returned rows for identity conflicts
before displaying at most 128 in position order. It drops every occurrence
of duplicate positions and rejects invalid positions; a response beyond
the scan limit produces no rows and an explicit warning. These bounds
limit projection and display, not the underlying HTTP payload size.

Synthetic fixtures cover the exact wire request, denied or invalid
responses, privacy projection, duplicate and limit handling, unsupported
versions, and opt-in navigation and expiry at 320 dp / 200% text. No live
PVE 8.4/9.2 ACLs, packet filtering, or physical Android/TalkBack behavior
were verified.
