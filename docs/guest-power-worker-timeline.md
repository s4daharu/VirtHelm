# Guest power worker history

**Guest → Overview → Review power worker history** opens a local timeline for
the displayed node, guest type and VMID. It uses only the current authorized
inventory and the recent task history already read with it; opening the
timeline does not fetch more tasks, logs, status, or guest details.

Rows show the operation, reported start/end in UTC and worker result
(OK, non-OK or unknown), newest start first. The
[versioned worker contracts](263-validation-guest-power-version-matrix.md)
cover direct start, stop, shutdown and reboot for QEMU and LXC. The reported
node, kind-specific operation, decimal target, principal and start time
must agree with the worker ID. Warnings, log-read sentinels, missing
results and normalized or conflicting exits are shown as unknown. A disputed process is withheld even when the
conflicting row names another operation or ID. Running and HA jobs, backups,
migration and clones are excluded. A truncated or malformed task collection
cannot establish unique process identities; no worker detail is displayed
from that collection. Permission-limited or failed node reads are identified
as limited coverage; an empty view is not evidence that nothing happened.

A VMID can be reused and a guest can move. A row for an ID is not proof of
the identity of an earlier guest, its actual power state, the effect of an
operation, or the cause of an incident. The view is scoped to a bounded
observation, not the full server history. It contains no raw UPIDs, actor
names, exit messages, log links, clipboard or controls. It expires on source,
session, foreground or access changes, route coverage, or the original
inventory deadline. Nothing is persisted and no live operation or independent
guest-state check is performed.

### Compare a current guest CPU sample

In **Incidents → Needs review** or **Acknowledged**, choose **Review nearby
direct guest power workers** on a current foreground guest CPU rule. The UTC
marker and percentage are the **latest usable sample** from the exact accepted
inventory. The marker is not when the rule first fired or when a problem
began. A rule can remain active below its trigger threshold because of
hysteresis. A missing sample can retain a signal in the inbox but cannot
open this comparison.

Only corroborated completed direct power intervals for that node, guest type
and VMID overlapping the inclusive 15 minutes on either side of the sample
are shown. Conflict checks run across the full loaded history before the
time filter. History has a separate read time; the portion of the requested
window after that time was not observed. Skipped reads, permission limits,
unreported workers and VMID reuse prevent conclusions about absence,
historical guest identity, power state or cause. This comparison makes no
additional request, provides no action or export, and expires with its original
sample, occurrence, source view, session or access.
