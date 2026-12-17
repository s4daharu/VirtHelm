# Remove one active Tasks filter at a time

In **Tasks**, each active State, Node, Actor, Operation, or Started
filter has a removable control next to the filter area. The controls
remain available when the filter picker is collapsed. Removing one
filter keeps the search text and every other selection. The existing
all-filters reset remains available.

The removal applies only to the same connection and the displayed
selection. An old action cannot clear a replacement filter. Removal
only re-filters the task list that is already loaded; it does not refresh
the connection, send a request, or change any task.

Synthetic widget tests check each filter's removal, preserved search and
other selections, a stale removal action, and wrapping controls at
320 dp / 200% text. Physical Android TalkBack acceptance remains open.
