# Compact guest browsing and separate provisioning

VirtHelm 0.1.81 addresses the guest-list part of the
[physical Android UI backlog](121-physical-device-ui-review-2026-11-24.md).
The guest list starts with full-width search. A single Filters button
puts status (including favorites and templates), type, node, tag, pool
and sort together. The button counts non-default choices; the list
shows the chosen status and saved view, and Clear filters resets both
search and filters. Reset inside the sheet affects the draft only
until Apply. Apply and Cancel stay visible while options scroll.

The bookmark button opens profile-scoped saved views. Saving, applying
or removing a named view uses the same local storage; no data migrates.
The plus button opens a separate Create workload sheet with VM and
container choices. The sheet and its result both require the same
connection generation and an eligible inventory; a refresh, disconnect,
stale or malformed inventory, or no online nodes prevents entry.
The existing wizards still own permissions, live checks and
confirmation. Cached inventory keeps its search-only, display-only UI.
No endpoint, credential, permission, or confirmation contract changed.

Widget regressions exercise the compact controls at 320dp and 200%
text, selecting templates, both wizard routes, creation availability
while the menu is open, discarding an old profile's draft, and
saving/restoring/removing a filtered view. A physical Android TalkBack
pass and live Proxmox acceptance remain open.
