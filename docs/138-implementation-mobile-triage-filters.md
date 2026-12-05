# Mobile incident and task review

VirtHelm 0.1.95 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Tasks keeps search in reach and groups state, node and actor options under
Refine recent tasks. Applied filters remain named when collapsed. Node and
actor use searchable pickers, including an Unknown actor choice when task
records lack an actor. If a selected node or actor is missing from a later
snapshot, the selection remains visible and can be cleared. These controls
filter recent server rows only; session-tracked operations stay separate.

Incidents names each filter group and labels the number shown in the current
view. Show all now exits notification focus, and switching to a different
triage view drops that one-signal focus. Reset filters is available once per
state rather than repeated above and within the no-results card.

No change to server queries, refresh timing, task outcomes, logs, or
acknowledgement semantics. The task pickers are scoped to the original
profile and connection generation; notification resolution keeps existing
exact-target and connection checks.

Local verification on Flutter 3.44.4: 566 Flutter tests, 24 Python tests,
formatting, static analysis, locked dependencies and generated Android
hardening checks. Tests cover full-list recovery after notification focus,
exact searchable node filters, unknown-only actors, a disappearing selected
node, and existing 320 dp / 200% text layouts. Android hardware, TalkBack and
live Proxmox validation remain separate.
