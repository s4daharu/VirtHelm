# Read-only Ceph pools and OSDs

VirtHelm 0.1.141 adds **Node → Overview → Ceph details**. Choose **Pools** or
**OSDs** to read that list via the selected online node. Opening the page does
not make a request. The results represent the reported cluster, not disks or
pools local to the selected node. Cluster status keeps its separate health
and raw-capacity view.

## Contract

| Read | PVE 8.4.22 source | PVE 9.2.26 source |
| --- | --- | --- |
| `GET /nodes/{node}/ceph/pool` | [Pool index](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Ceph/Pool.pm#L34-L48) | [Pool index](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Ceph/Pool.pm#L34-L48) |
| `GET /nodes/{node}/ceph/osd` | [OSD tree](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Ceph/OSD.pm#L90-L105) | [OSD tree](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Ceph/OSD.pm#L92-L129) |

Both APIs check either `Sys.Audit` or `Datastore.Audit` on `/`. The client
does not request broader permissions or try another node. Existing HTTPS,
credential, retry and redirect controls apply. Each view initiates at most
one pending read of each kind; a delayed response for the other view cannot
replace the selected result.

The app shows pool identity, reported type, used bytes and placement groups,
or OSD ID, reported up/down state, in/out placement state and recognized
device class. Missing values do not become zero or healthy. It does not infer
usable pool capacity from raw cluster bytes. The projection ignores device
paths, host metadata, CRUSH bucket names, flags and configuration details.
Pool IDs allow the older decimal-string encoding and the newer integers.
[Identity checks](309-fix-ceph-inventory-scan-coverage.md) scan up to 1,024
pool rows while displaying entries from only the first 256. The OSD tree
scan remains limited to 1,024 entries across 24 levels. If either scan
cannot cover the response, that list is withheld instead of shown as
empty. Duplicate identities and malformed records within the coverage
limits are suppressed and marked partial.

Reads are bound to the current foreground session, the exact online node,
and a specific fresh inventory observation. Connection loss, a refreshed or
expired inventory, leaving the page or backgrounding drops the result.
There is no scheduled collection, data persistence, repair or other write.

## Acceptance

Synthetic parser, gateway and widget regressions cover the contract and
limits, denied responses, separate requests, stale results, and 320 dp /
200% text. Live PVE 8.4/9.2 access with and without Ceph or scoped audit
privileges, and physical Android/TalkBack checks, remain open. This is not
storage-remediation or backup-integrity evidence.
