# Mobile Guest overview

VirtHelm 0.1.106 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- Identify the exact guest and original node before reading its utilization.
  At enlarged text, use the full card width for identity rather than its icon.
  Review observation age and coverage separately from power and clone availability.
- Distinguish live, partial, refreshing, last-observed, and absent inventory.
  Keep previously observed readings labeled during refresh. If the guest is
  missing from the snapshot, do not show placeholder readings.
- Group disk and uptime, and move pool and tags to wrapping organization rows.
  The footer remains the source of action availability and disable reasons.
  The section menu, swipeable tabs, and Proxmox operation safeguards are unchanged.

Local checks cover reading transitions, blocked actions and a 320 dp layout at
200% text. Physical Android, TalkBack and live Proxmox validation remain separate.
