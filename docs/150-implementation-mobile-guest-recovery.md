# Mobile Guest Recovery navigation

VirtHelm 0.1.107 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- The Recovery tab opens on Snapshots. Its pinned section picker also opens
  Backups or Backup evidence without scrolling past loaded snapshot rows.
- Backups contains one-off backup review, exact-guest archive visibility, and
  read-only restore planning on the selected archive. Backup evidence keeps
  recent task outcomes distinct from archive visibility, integrity verification
  and tested restores.
- Switching sections does not make requests, start operations, or lose
  already loaded data for the active guest. Existing scope, session checks,
  operation reviews and preflight guards are unchanged.

Local widget checks cover section switching at 320 dp and 200% text, explicit
snapshot and archive loading, and redaction after a session change.
Physical Android, TalkBack and live Proxmox validation remain separate.
