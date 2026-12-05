# Read access for the active connection

VirtHelm 0.1.125 adds **Read access** to the active connection card in
**Settings → Connections**. Check the cluster root or choose a node or
storage ID from fresh visible inventory. Each action queries exactly one
path using the existing
[`GET /access/permissions?path=…`](https://github.com/proxmox/pve-access-control/blob/7596eb2310938e19cb64b61e1d0544f5eaeab264/src/PVE/API2/AccessControl.pm)
contract. It omits `userid`, so it checks only the authenticating API
token. It does not fetch the full ACL tree or edit privileges.

The page reports `Sys.Audit` for cluster and node scopes and
`Datastore.Audit` for storage scopes. It distinguishes a valid grant,
a grant not listed at the exact path, and an unknown result when the map
is absent or incomplete. A non-propagating grant is still effective at
the requested path. These are hints, not endpoint or operation guarantees.
An inventory ACL failure does not prevent the cluster self-check; it
does prevent selecting IDs from unavailable inventory.

Scope choices are capped at 64 distinct visible IDs per kind. Results
belong to the exact active configuration and connection, network and
auth session. Scope changes discard late replies. No other token, raw
permission response, or credential is shown or saved.

Synthetic tests cover exact GET parameters, missing and malformed maps,
denied inventory, auth failure, and the large-text scope picker.
Live PVE 8.4/9.2 ACL and physical Android TalkBack checks remain open.
