# Backup investigation: selected worker evidence

From Backup schedules → Backup task follow-up, select **Investigate worker**
beside an eligible non-OK worker. The workspace opens from loaded evidence
without contacting the server. The original **Open non-OK task** link stays
available under its existing rules.

A caller selects a non-OK worker from the accepted Backup task follow-up report.
The controller admits that particular report object and worker only while the
original connection, foreground, inventory and task window remain current.
An equal-looking replacement row or another report cannot stand in for it.
Even if accepted, the source is a bounded history window, not the whole server.

The selected online node and worker process must be unique. The reported
operation, direct decimal resource ID, submitting actor and start must agree
with the UPID. The bounded reported finish and exact non-OK exit must be
usable. A warning, missing worker-log result, disputed ID, uncertain date or
unscannable process claim is not confirmed evidence. Missing rows that could
hide a second claim withhold the case. Failed/denied node reads, when compatible
with the observation, are reported separately; they do not establish absence.

The observation gives the inventory read time, task-history read time, reported
worker interval and limited node coverage. These are distinct. It does not
expose names, VMIDs, UPIDs, exit text or log lines, and makes no claim about the
worker's cause, a policy, a present-day guest, archive integrity or recovery.
Starting a case does not inspect task details or review guest recovery. The
optional **Read task status and log** button requests only the existing task
status and first log page for this exact worker. A read can be requested once
in this workspace; no additional pages are read automatically. The status
reply must match the selected worker before the log is requested. Each
endpoint receives at most one request; a transient failure is not retried
from this workspace. It reports a
separately dated status observation and log page coverage, not raw replies or
diagnostics. A later OK does not erase the earlier reported non-OK result.
Unavailability does not mean the log is empty, and a readable first page does
not establish complete log coverage.

Any later guest review must be independently selected, scoped and dated;
matching a VMID, filename or timestamp does not link it to the worker.

Consumers must re-check the case on render and activation, and retire it when
their route/controller is replaced or loses its authorized foreground. Explicit
retirement and source replacement cannot revive an old case. Closing or
retiring a case does not modify the original task history or follow-up screen.

The two read paths use the existing [PVE task APIs](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Tasks.pm#L1830-L2200).
The investigation verifies the returned worker identity on the status read
and uses the same bounded page-zero log contract as Task Details. This
option does not change retries or reply handling in the ordinary viewer.

The workspace retires when covered, backgrounded, locked, or when its source
or owner changes. Pending responses cannot supply evidence after retirement.
The review is not saved and does not run a backup, restore, or any other
server operation.

**Preview handoff** prepares fixed fields from this exact case and, when
accepted, the separately dated task status and first-page coverage. No
confirmed inspection evidence does not mean a read was never attempted.
The report includes no identities, raw replies, log clues, or log text.
It does not check the cause, archive association, guest backup outcome,
or recoverability. **Copy handoff** is available only after preview and
copies exactly the reviewed text. The device may retain clipboard text.
Starting a task check resets the preview; completing the check does not
reopen it. Nothing is copied when preparing, reading, or closing the
workspace.
