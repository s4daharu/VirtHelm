# Read-only node service status

VirtHelm 0.1.142 adds **Node → Overview → Services**. It lists the service
units reported by Proxmox for that node, with failed units first. This is
not a list of every process or a cluster health check. A service can be
reported active after its process exited; the view keeps those facts
separate. The unit state is reported independently of current activity.

## Read contract

The app sends a parameter-free, origin-bound `GET /nodes/{node}/services`
only upon opening Services or pressing Reload. The node route is registered
in
[8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Nodes.pm#L136-L139)
and [9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Nodes.pm#L133-L136).
Both service-list handlers check `Sys.Audit` on `/nodes/{node}`:
[8.4.22 handler](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Services.pm#L137-L180),
[9.2.26 handler and schema](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Services.pm#L140-L259).

The app allowlists node and unit identifiers and recognized state values,
removes duplicate identities across a bounded response, and shows at most
128 rows after sorting failures first. As of 0.1.238, responses above
1,024 rows are reported as too large instead of trusting a prefix. Provider
descriptions, arbitrary fields and raw failures are not displayed or stored.
Empty, partial, denied and unavailable results are distinct.
Responses are bound to the exact online node, current validated foreground
session and specific fresh inventory observation. Changing or losing that
scope hides the result and discards late replies. The screen does not
auto-refresh, run host commands, read service logs, change ACLs, or
start, stop or restart anything.

The adjacent APT update-list GET is not used here: the
[8.4.22 handler](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/APT.pm#L203-L244)
and [9.2.26 handler](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/APT.pm#L251-L292)
require node-scoped `Sys.Modify` and can regenerate a server-side cache.

Synthetic tests cover exact GET scope, denied and malformed responses,
duplicate and partial lists, opening the screen at 320 dp / 200% text,
and clearing evidence when the app goes to the background. Live Proxmox
8.4/9.2 service and restricted-ACL fixtures and physical Android/TalkBack
checks remain open.

## Compare two manual reads

In **Node → Inspect → Services**, open the list and use the existing **Reload**
button. **Review changes since last read** compares only two consecutive,
complete responses for the same exact node, accepted at different times. It
adds no GET and does not poll. The two UTC timestamps are when the app accepted
each list, not when a service changed. Comparison requires an exact node
name, not an alias or placeholder; this extra requirement does not change
which names are allowed by the existing Services list.

Activity, execution and boot settings are compared independently for each
exact unit ID. Confirmed transitions into and then out of failed activity
sort first; inactive is not a failure. A unit in just one complete list is
“not reported” in the other, not installed, removed or stopped by inference.
Unrecognized/absent field values are not comparable. Malformed/duplicated IDs
or a response beyond the list limits withhold the comparison entirely.

Reload immediately hides the previous comparison. Covering the page (even
briefly), leaving the source Inspect tab, changing or disposing the node detail
owner, locking the app, losing the current foreground session or inventory,
or exceeding the original inventory deadline retires the review. A late response cannot restore it.
Nothing is persisted or exported. No service control, logs or new request
paths are introduced. The Back button and Android Back both return to the
Services list first. The existing live/physical fixture limitations apply.
