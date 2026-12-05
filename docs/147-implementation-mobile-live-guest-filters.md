# Mobile live Guest filters

VirtHelm 0.1.104 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

The live Guests list names each applied status, type, node, tag, pool and
nondefault sort. Each can be removed independently. A selected dimension
that is missing from the loaded snapshot is labeled not visible rather than
silently cleared. Removing a filter updates the current list without
rewriting a saved view. The view can be reapplied from Saved guest views.

The header differentiates live, partial, refreshing and last-observed data,
and the count distinguishes mixed guest entries from template-only results.
No API calls, refresh timing, permissions, cache behavior or guest-action
safeguards changed.

Local verification on Flutter 3.44.4: 580 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Extended regressions cover an applied tag disappearing at 320 dp and 200%
text, removing one refinement, and reapplying the unchanged saved view.
Physical Android, TalkBack and live Proxmox validation remain separate.
