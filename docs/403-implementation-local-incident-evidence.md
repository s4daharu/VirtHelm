# Local incident evidence

Two opt-in investigations reuse evidence already loaded in the foreground.
Neither makes a new request, persists the investigation, or changes a server.

## Recovery points around an incident

Within an exact datastore, namespace and backup group, enter a UTC incident
time and find the nearest reported snapshot at or before it and the next
reported snapshot strictly after it. The result is limited to loaded records,
not the rendered list filter. A disputed closest timestamp is reported as
ambiguous rather than silently substituting a farther snapshot. Missing,
incomplete or capped evidence cannot establish the absence of a backup.

This is not a recovery recommendation, archive integrity check, or restore
test. It uses the scoped list already covered by
[the PBS browser contract](180-implementation-pbs-browser-preview.md)
and [recovery-point comparison](392-implementation-backup-server-recovery-point-comparison.md).

## Completed tasks that overlapped

Open **Task details → Task evidence → Compare worker times** to compare
its reported interval with completed workers in the accepted bounded history
on the same node. An explicit start must agree with the worker's reported
identity, and an explicit end must not be later than the read. Only positive
whole-second overlaps count. Missing, invalid, ambiguous, or stale records
cannot establish an overlap. An empty comparison does not mean the node had
no other work.

This is a time comparison, not a causal finding, shared guest association,
or confirmation of a task's downstream effects. It uses the existing
[bounded recent task read](310-fix-recent-task-scan-coverage.md) and
[accepted history window](391-implementation-observed-backup-task-followup.md).

The workflows are covered by synthetic tests. They do not replace live ACL,
PVE/PBS compatibility, signed Android accessibility, or operation acceptance.
