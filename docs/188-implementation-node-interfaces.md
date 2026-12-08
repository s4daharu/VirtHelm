# Read-only node network interfaces

VirtHelm 0.1.145 adds **Node → Overview → Network interfaces**. It shows the
interface names, types and boot settings Proxmox reports for that node.
It is not a connectivity test or a complete inventory of links, VLANs or
bridges. The server may omit bridges the API token cannot see.

The app only uses `GET /nodes/{node}/network`, without filters. The
[PVE 8.4.22 index](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Network.pm#L234-L267)
and [PVE 9.2.26 index](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Network.pm#L264-L297)
allow authenticated users; both filter local bridges using `SDN.Audit` or
`SDN.Use` as shown in the [8.4.22 handler](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Network.pm#L375-L433)
and [9.2.26 handler](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Network.pm#L416-L493).
The gateway uses the existing origin-bound authenticated transport. It does
not request new privileges or try another endpoint when denied.

The server can return a top-level `changes` field next to `data`. When it
reports pending changes or returns an unrecognized marker, the app suppresses
interface activity instead of presenting staged configuration as applied.
Only the marker state is kept; the change text, addresses, gateways,
comments, alternative names and raw configuration options are not kept or
displayed. Without a reported change marker, an explicit activity flag is
labeled as reported by Proxmox. Missing flags do not become false. The app
displays entries from the first 256 rows. [Bounded identity checks](307-fix-node-inventory-identity.md)
flag malformed, ambiguous, truncated or unverifiable lists.

Read on open or Reload only. Results are scoped to the exact current online
node, foreground authenticated connection and a fresh inventory observation.
Scope loss hides the content and drops late replies. No background reads,
persistence, configuration edits, apply/revert controls, or host shell use.

Synthetic fixtures check ACL failure, response envelopes, pending flags,
bounded rows, and large-text route redaction. Live PVE 8.4/9.2 filtered
inventory, staging and physical Android/TalkBack validation remain open.
