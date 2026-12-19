# Organize connections by site and check backups before maintenance

- **Settings → Connections → Edit site group** assigns a local label to one
  saved PVE connection. Filter the connections list or quick switcher by site
  without contacting a server or switching the active connection. Labels are
  not credentials or portable settings. A failed server identity change can
  restore the prior label only when the old credentials and profile metadata
  are confirmed restored. Uncertain site labels are withheld rather than
  presented as confirmed. See [local connection site groups](local-connection-site-groups.md).
- **Nodes → Inspect → Maintenance review → Workload checklist → Check backup storage**
  lets an operator choose one storage for one eligible workload and read its
  visible archives before returning to the same checklist. Reading is explicit;
  a complete empty result applies only to that storage. An unavailable or partial
  read does not establish absence, and an archive date does not establish
  recoverability. See [maintenance workload backup follow-up](maintenance-workload-backup-followup.md).

Neither workflow modifies server state. These changes add no background
scan, restore, credential export, or live-server or physical-device acceptance.
