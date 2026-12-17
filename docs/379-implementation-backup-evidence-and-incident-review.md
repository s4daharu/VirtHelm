# Scoped backup evidence, offline restore timing and incident review

- [Backup evidence](backup-evidence-scope.md) identifies the current archive
  listing's storage and observation time, explains incomplete results, and
  offers a local shortcut to Backups. Viewing evidence does not load archives.
- The [test-only restore rehearsal](377-validation-offline-restore-rehearsal.md)
  now has a bounded evidence window starting at synthetic submit. Expiry
  rejects late evidence rather than retrying; a known terminal task outcome
  stays known. This is not a live restore or a production timeout policy.
- **Incidents → History → Refine results → Review status** filters local saved
  occurrences by their recorded review marker. It composes with history period,
  search, severity, and source. It does not change live incident review,
  acknowledgments, saved data, or refresh behavior. See the existing
  [Incident History period filter](370-implementation-incidents-history-last-observed.md).

The [release acceptance handoff](278-release-acceptance-handoff.md) still
applies. No network endpoints, permission gates, production restore controls,
or persistence formats changed, and this checkpoint does not verify a backup
or claim that an archive can be recovered.
