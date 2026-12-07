# Keep PBS preview metadata consistent across the bounded response

The session-only PBS browser still displays only the first 250 response
rows. It now checks the entire parsed list (up to 4,096 rows, within the
existing 1 MiB body limit) for duplicates of a visible backup group or
snapshot. If a duplicate occurs after the display cutoff, the group count,
snapshot size, protection and verification report are suppressed as
appropriate. An unrelated group, snapshot or namespace cannot
invalidate the selected row. Oversized lists are unavailable rather than
shown as a trustworthy partial list.

The existing read-only operations, HTTPS/authentication, session limits
and first 250 row behavior remain unchanged. There is no new request,
permission, pagination mechanism or integrity claim. Synthetic tests
cover late conflicts, unaffected neighbors and the separate scan limit.
Live PBS 4.2 and Android acceptance remain open.
