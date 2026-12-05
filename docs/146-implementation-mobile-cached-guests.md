# Mobile cached Guests browser

VirtHelm 0.1.103 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

The cached Guests tab puts the snapshot age and read-only limits first.
Search and the All, VMs, Containers and Templates filters work on already
saved identities. Matching and total counts remain visible, and the empty
state offers a reset. The list is sorted once per snapshot rather than on
every keystroke, and rows are built on demand.

Cached search and filters are independent of the live Guests workspace and
reset when the view changes session or returns to live data. Cached rows
still expose no details, metrics, provisioning or guest actions. Pull to
refresh uses the existing foreground path. No cache fields, retention,
permissions, dependencies or Proxmox calls were added.

Local verification on Flutter 3.44.4: 580 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Regressions cover 5,000 cached entries at 320 dp / 200% text, clearing filters,
display-only templates, and keeping the live search intact after reconnect.
Physical Android, TalkBack and live Proxmox validation remain separate.
