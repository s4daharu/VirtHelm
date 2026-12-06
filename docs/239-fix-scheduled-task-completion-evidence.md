# Keep unknown completion data out of scheduled task alerts

VirtHelm 0.1.196 treats an unknown task result, a failure without
a completion time, or an invalid completion time as incomplete
scheduled evidence. The check preserves the last known task alert
state and its saved marker instead of advancing it with uncertain
data. It accepts integer completion times no later than the phone's
time when that response was received; a server clock ahead of the phone
can make this check incomplete until the clocks agree.

A running task supplies no completion time. An explicit success with
no end time can be read but cannot advance the saved marker. Both status
shapes already supported by the app remain available: a terminal status
in the status field, or stopped with a separate result. No task
requests, permissions, schedules or notification preferences changed.
This change does not rewrite an existing persisted marker.

Standalone Kotlin fixtures cover active tasks, both status shapes,
unknown results, string/decimal and future completion times, and the
exact observation boundary. See [identity checks](234-fix-scheduled-task-identities.md)
for the separate scoped-response gate. Live PVE and Android WorkManager
runtime were not tested.
