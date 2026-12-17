# Guided guest power review

**Guests → Review guest power → Review → Start guided review** opens a checklist
for up to ten selected workloads, in selection order. It keeps the original
profile, connection generation, inventory snapshot, requested action, and exact
guest objects. An ambiguous selection cannot start the checklist.

Each step shows one node, guest type, VMID, reported state and the existing
local or explicitly requested read-only check finding. The operator can record a
review or defer that workload. A blocked or unknown result cannot be recorded
as reviewed. A deferral is explicit; the app never advances on an unresolved result.

A matching row can explicitly open the same **Guest details** page as a normal
inventory tap. Opening does not choose a command, start a confirmation, call a
new read endpoint, or submit a task. The normal per-guest controls and their
existing independent confirmation, preflight and task tracking remain unchanged.
Returning does not advance the checklist or mark a request successful. Existing
Guest details behavior, including recents, is unchanged.

If inventory or connection scope expires, the checklist is discarded rather than
retargeted, including when a separately chosen operation refreshes inventory.
Opening Guest details does not weaken this boundary. There is no persistent
queue, restart recovery, bulk command, automatic routing, submission or replay.
The completion screen lists reviewed and deferred workloads, not operation outcomes.
