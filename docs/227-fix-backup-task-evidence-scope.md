# Keep unrelated and stale tasks out of backup evidence

VirtHelm 0.1.184 limits the **Guest → Recovery → Evidence** view to
recent backup tasks on the guest’s current node with the exact VMID.
A reused VMID on another node cannot contribute an outcome, and an
ambiguous VMID in the current inventory contributes no task rows. The
broader Tasks tab remains available for historical work.

If recent task history is incomplete, stale or being refreshed, the
evidence card marks task evidence unavailable instead of showing a prior
success as current. The visible same-node task list can still provide
last-observed context with its existing task-history warning. Task status
never proves that a task produced a specific archive, and never upgrades
archive confidence or authorizes restore.

This changes local presentation only. No calls, permissions, restore
operations or persistent data are added. A widget regression places a
second node’s failed task beside a matching successful task, then marks
history stale and checks that the success disappears from the evidence
card. No server or physical Android testing was performed.
