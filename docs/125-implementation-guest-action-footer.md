# Responsive guest action footer

VirtHelm 0.1.82 closes the pinned guest action footer item from the
[Android UI backlog](121-physical-device-ui-review-2026-11-24.md).

- At large text or limited width, the primary power button gets its own
  full-width row. Migration, deletion, and more power actions stay together
  below it; wider layouts keep one row. Menu labels can wrap without
  shrinking. The same actions, labels and confirmation paths remain.
- An action blocker appears in a single pinned, untruncated notice with
  live-region semantics. An independent partial-inventory warning remains
  visible on Overview if a different condition is blocking the footer.
  Last-observed status and snapshot timestamps remain in Overview.
- Template clone controls show the actual blocker when cloning is disabled
  by stale or incomplete inventory, refresh, or a pending or ambiguous
  operation, instead of suggesting the clone wizard is available.
- Session, inventory, permission and mutation preflights are unchanged.
  No new Proxmox request or operation was added.

The synthetic 320dp/200% text tests cover reachability, the power menu,
a partial-and-pending state, and stale/pending template controls.
The physical TalkBack traversal and live Proxmox acceptance remain open.
