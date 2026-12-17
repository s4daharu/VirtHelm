# Observed backup task follow-up

**Home → Backup schedules → Backup task follow-up** reviews one recent task
window already read for the current foreground connection. Opening this
report issues no request and does not reload or filter server task history.
A refresh at Home can supply a new window. The report rejects obsolete,
background-spanning or failed refresh data, and expires with the inventory,
profile, network, authentication or foreground scope. Its task detail
shortcut only opens the existing read-only inspector for an exact still
visible task on the matching online node, after an explicit tap. A new
task observation retires that shortcut and its open inspector, even if
the same task remains visible. The original window is checked across both
status and log reads. The time limit starts when inventory is accepted,
not when the task read completes; a device clock correction cannot renew it.

## What it shows

The report compares direct `vzdump` worker outcomes. Both a task row and its
UPID must identify a direct backup worker for the observed node. Where the
row and the worker ID agree on a canonical VMID, workers can be grouped by
that reported node and VMID. This is not proof of one guest incarnation.
Workers without an exact VMID are kept separate; disputed task identities,
unusable nodes and malformed rows do not supply follow-up evidence.

For each observed non-OK group, the report can show the most recent known
finish time and a separate later OK worker. The later worker must start
strictly after the end of the uniquely dated non-OK worker. Ties, missing
dates, overlaps and contradictory worker times cannot establish that order.
A row start must match the UTC seconds encoded in its canonical UPID
([PVE 8.4][upid84], [PVE 9.2][upid92]); the UPID is not a substitute for a
missing or contradictory row timestamp.
A possible later successful worker is not proof of recovery or of a verified
archive. The report never substitutes a start time or the device clock for
a missing finish time. The read time is shown independently from worker
timestamps.

The original task request is already limited to 20 rows per read node and
60 combined. A visible negative or positive worker result is only a report
within that window. Partial or omitted history and denied or unavailable
nodes are identified separately. No visible failure does not mean backups
are healthy, and no visible later OK does not mean a later attempt failed
or never occurred.

## Why this is not scheduled-job status

Pinned [PVE 8.4 Backup index][schedule84] and [PVE 9.2 Backup index][schedule92]
derive `next-run` from server time and configured schedules, not historical
completion. The pinned [PVE 8.4 worker][worker84] and [PVE 9.2 worker][worker92]
use a VMID worker ID only when exactly one VMID is selected, and no VMID
otherwise. A configured job ID is not that task ID. Jobs, worker results,
archive visibility and restore testing remain independent observations.

Tests use recorded task rows and fake connections to check exact identity,
clock and ordering ambiguity, incomplete history, expiry on refresh or
foreground changes, stale clicks, and the 320 dp/200% layout. Nothing in
this report enables backup operation retry, restore, background polling,
persistence/export, or live server/device acceptance.

[schedule84]: https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/PVE/API2/Backup.pm#L112-L167
[schedule92]: https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2/Backup.pm#L169-L224
[worker84]: https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/PVE/API2/VZDump.pm#L157-L163
[worker92]: https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2/VZDump.pm#L159-L166
[upid84]: https://github.com/proxmox/pve-common/blob/91962804ffce2cdb70261f03b2df5c0b7a0a2c4d/src/PVE/Tools.pm#L1108-L1153
[upid92]: https://github.com/proxmox/pve-common/blob/24efad6f8bc20dd5bd0fd06cfd9dfadb42248b8a/src/PVE/UPID.pm#L15-L48
