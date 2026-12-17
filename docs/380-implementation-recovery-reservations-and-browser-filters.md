# Recovery point observations and read-only browser filters

- **Guest → Recovery → Backups** summarizes the dated recovery points in the
  loaded archive list for its exact storage. The oldest and latest points and
  longest observed interval describe that listing, not a backup schedule,
  retention policy, missed run, coverage guarantee, or archive integrity check.
- The [offline restore rehearsal](377-validation-offline-restore-rehearsal.md)
  models a bounded shared reservation for a synthetic origin and cluster-wide
  target VMID. Conflicting attempts cannot submit, even across node or guest
  kind. No cleanup or VMID reuse is inferred from a successful, failed, or
  uncertain outcome. This in-memory fixture is not durable or production code.
- **Storage** can refine its already loaded list by exact node and reported
  state, independently of content and search.
- **Proxmox Backup Server** verification and prune job views can refine their
  loaded rows by reported outcome and still search by ID or namespace.
  An unreported or unrecognized outcome is not a verified failure or success.

No new endpoints, requests, preference writes, permission changes, or live
restore capability are introduced. The [release acceptance handoff](278-release-acceptance-handoff.md)
still governs live validation.
