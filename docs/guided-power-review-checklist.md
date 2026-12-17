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

## After an individual request

If the request you confirmed on Guest details is still pending or uncertain,
the Overview can show two separate clues. **Worker task** says whether this
submission returned a task reference; it does not infer a worker from a similar
task in history. **Guest state** reports the inventory reading only when there
is a fresh observation and a single matching online node. Even if the guest is
now in the state you wanted, that does not prove this request caused it. Check
the original worker in Tasks or Proxmox and refresh the guest separately; do not
repeat an uncertain request.

The follow-up belongs to that open Guest screen. Changing the connection,
covering the page, losing the exact guest or releasing the hold discards it.
Reopening Guest details does not reconstruct it from another task or a VMID
hold. The panel performs no reads or writes and cannot clear the hold.
