# Model storage demand and review guest storage relationships

- **Storage → Overview → Model storage demand** compares hypothetical disk,
  volume, and copy sizes plus an optional reserve against one selected pool's
  reported available bytes. It does not allocate space or establish that a
  workload will fit. See the [demand worksheet](storage-demand-worksheet.md).
- **Guest → Configuration → Review storage relationships** uses an already
  loaded configuration and an accepted storage overview to match supported
  disk or mount slots to pool IDs on that guest's node. This does not verify
  that a volume exists, is attached at runtime, or can be migrated or restored.
  See [guest storage relationships](guest-storage-relationships.md).

Neither review makes additional server requests, changes server state, or
persists results. Physical-device and live-server acceptance are not implied.
