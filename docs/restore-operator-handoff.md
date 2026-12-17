# Local restore operator handoff

In **Guest → Recovery → Backups**, **Open handoff** appears on an
eligible same-node alternate-VMID preflight result. It reuses the
current guest, selected archive, and exact destination evidence
without refreshing the preflight. The
checklist covers current destination state, separate archive integrity
evidence, isolation, separate task and target observations, and boot,
data and application checks. Checking a box means it was reviewed,
not that it passed. Marks are transient and are never saved.

Only reviewed, redacted fields enter the checklist: type, source
and target VMIDs, the preflight time, a reliable archive creation time
if available, and the date/outcome of a matching local operator
report, if available. Infrastructure names, volume paths and raw
server text are not shown or exported. A local report is separate
from PVE preflight evidence and does not describe the proposed
destination. An operator report is not a test performed by VirtHelm.

Blocked or contradictory preflight evidence cannot produce a
handoff. Existing scope loss, route coverage, a clock reversal
observed in the view, or five minutes from observation expires the
handoff and clears reviewed marks. The same view cannot become
current again. The display window is not a promise that preflight
conditions remain valid.

This view does not refresh PVE/PBS, reserve a VMID, check restored
capacity, perform verification, or submit a restore. See
[read-only preflight](92-implementation-restore-plan-preflight.md) and
[offline rehearsal](377-validation-offline-restore-rehearsal.md).
