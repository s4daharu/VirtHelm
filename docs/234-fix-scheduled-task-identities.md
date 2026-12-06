# Require exact task identities before scheduled failed-task alerts

VirtHelm 0.1.191 checks every row in the Android scheduled failed-task read
before using it to decide whether to notify or advance the task watermark.
The task UPID must match the requested node and any separately reported
node. A repeated identity, malformed identity or response larger than
the requested 20 rows marks the task check incomplete. The previous
watermark is retained, and this check cannot report a new failure or
clear a previously recorded one. It does not stop independent node or
threshold checks.

This is the scheduled counterpart to the [foreground task identity
check](232-fix-task-history-row-identity.md). Foreground browsing can show
clean neighboring rows; a scheduled check requires a complete task
response before changing the saved alert state. HTTPS, request count,
credentials, cadence and notification settings are unchanged.

The standalone Kotlin identity fixture covers scoped node and UPID
matching, duplicate and malformed identities, and the response cap.
Generated-runner and source checks verify the policy is installed before
status and watermark evaluation. No live PVE, WorkManager runtime or
physical notification test was performed.
