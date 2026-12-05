# Mobile saved Guest views

VirtHelm 0.1.105 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Saved views show their search, status, type, node, tag, pool and sort when
applicable. Save shows the criteria it will store. Typing a name that
already exists on this connection, regardless of case, requires explicit
replacement confirmation. Removing a view also requires a named
confirmation and does not change any workload.

Applying or removing a view, or confirming a replacement, checks that the
reviewed view and connection session are still current. Editing the active
Guest filters alone does not modify saved views. The repository format,
existing limit and matching behavior are unchanged.

Local verification on Flutter 3.44.4: 581 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Regressions cover the save preview, cancellation and explicit case-insensitive
replacement at 320 dp / 200% text, and confirmed removal.
Physical Android, TalkBack and live Proxmox validation remain separate.
