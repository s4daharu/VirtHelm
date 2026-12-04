# Mobile task review

VirtHelm 0.1.86 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md)
in inspection screens opened from Tasks or Incidents.

- Task title, node and status are grouped at the top. Status and log failures
  appear separately so one unavailable response doesn't hide the other.
- Page buttons stay at the bottom of the screen; readers don't have to scroll
  through a full log page to find them. Log lines are rendered as they come into
  view. Paging keeps the existing on-demand 100-line request and 500-line cap.
- The task identifier stays collapsed until explicitly opened. No old log or
  identifier remains visible during a new read or after a connection change.
  Reusing a mounted detail screen for another task discards the prior request
  from the display and starts the new task at its first page.
- The incident filter header names the selected severity and source even while
  collapsed. Filtering and acknowledgement scope are unchanged.

No new endpoints, background reads, clipboard behavior, stored log data,
permission changes or mutations are introduced. Device, TalkBack and live
Proxmox acceptance are separate.

Local validation passed with pinned Flutter 3.44.4: 539 Flutter tests, 24
Python tests, formatting, analysis, repository checks, the dependency lockfile,
and generated Android runner hardening. The new tests cover pagination at
320 dp and 200% text, the final-page cap, split status/log failures, and stale
responses from a previously displayed task.
