# Filter directly from the recent-task summary

In **Tasks**, tap **Running**, **Succeeded**, **Failed**, or **Unknown** in
the summary to filter recent server tasks by that state. Tap the selected
state again to clear only that state filter. The shortcut and the State
picker stay in sync; other search and filter settings stay in place.

The counts reflect the current search, node, actor, operation, and
start-time filters. Counts still show the other states while one is
selected, so switching states doesn't require clearing the rest of the
filters. Empty unselected states are disabled; a selected state can
always be cleared, including after its count becomes zero.

This is a local view of the current, permission-limited server snapshot.
It does not refresh Proxmox, touch task logs or session tasks, or imply
that all server history was available. Synthetic regression coverage
checks contextual counts, toggle behavior, and 48 dp controls at 200%
text on a 320 dp layout. Physical Android acceptance remains separate.
