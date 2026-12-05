# Mobile node browser

VirtHelm 0.1.98 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Home previews up to three visible nodes and prioritizes reported states other
than online. Browse nodes opens a lazily rendered list from the same snapshot.
Search matches displayed names and reported statuses case-insensitively,
without additional server requests. Node names wrap, and CPU, RAM and uptime
reflow at large text while respecting the existing metrics preference.

Retained observations are labeled. Opt-in cached rows remain display-only,
show no metrics and cannot open Node details. Open browsing screens hide old
rows on a connection or session change. Available live-snapshot rows use the
existing exact-node detail and on-demand history.

Storage and Nodes share the search, scrolling, explicit refresh and session
handling UI. Existing storage behavior and server/credential policies are
unchanged.

Local verification on Flutter 3.44.4: 571 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Regressions cover 320 dp at 200% text, prioritized Home previews, exact-node
navigation, display-only cached nodes, profile changes and storage browsing.
Physical Android, TalkBack and live Proxmox validation remain separate.
