# Mobile storage browser

VirtHelm 0.1.97 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Home previews at most three storage entries, with a visible count and a
Browse storage action. The browser lazily builds rows from the already loaded
snapshot. Search matches storage name, node, type or content. A shared pool
may appear on more than one node; neither screen aggregates these entries as
cluster capacity. Each row shows its node, reported capacity and status.
Missing capacity is not plotted.

Partial loads and retained observations have distinct explanations and never
appear as up-to-date capacity. The browser redacts results after a connection
or session change. Opening a row uses the existing exact-node storage detail
and its on-demand capacity history. Browsing and search make no additional
requests. Pull to refresh uses the existing foreground refresh path.

Local verification on Flutter 3.44.4: 569 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Regressions cover 320 dp at 200% text, the bounded Home preview, a 40-entry
partial snapshot, no-match search, exact-node selection of a shared pool,
and stale or expired views. Physical Android, TalkBack and live Proxmox
validation remain separate.
