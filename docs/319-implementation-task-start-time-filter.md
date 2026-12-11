# Filter recent tasks by start time

In **Tasks → Refine recent tasks → Started**, choose **Past hour**,
**Past 24 hours**, or **Past 7 days**. These filters combine with search,
state, node and actor. **Any time** restores entries whose start time is
unknown; **Clear filters** resets all selections.

The time window is anchored to the local clock when chosen or when a new
server task snapshot arrives. Both boundaries are inclusive. Unknown
start times and times beyond the window are excluded rather than guessed.
No extra request is sent, and the filter only uses already-visible recent
server tasks. The separate **This session** task list and snapshot summary
are unchanged. Connection changes reset the filter.

This implements a local UX-05 slice, not a historical server query.
Proxmox ACLs, partial reads, retention and scan limits can hide tasks.
The filtered count is not proof of everything that ran. Tests exercise
inclusive boundaries, composition with node/state filters, missing
timestamps, and Android-width large-text navigation. Live acceptance and
physical accessibility testing are unchanged.
