# Compare loaded worker, snapshot, and storage observations

- **Task details → Compare worker times → Compare reported durations**
  compares two distinct completed workers of the same operation and node.
  It shows reported elapsed seconds, not workload performance or cause.
  See [worker duration comparison](task-worker-duration-comparison.md).
- **PBS → Snapshots → Compare reported snapshot counts** compares the
  selected group's reported count with distinct timestamp rows in its first
  accepted Snapshots response. These are separate reads, not a coverage or
  missing-backup test. See [PBS snapshot counts](pbs-snapshot-count-comparison.md).
- **Storage → Guest volumes → Match reported guest IDs** looks up an
  explicit volume-row guest ID against already-loaded inventory of the
  same guest kind. A match does not establish attachment, ownership, or
  deletion eligibility. See [guest volumes](194-implementation-storage-guest-volumes.md).

These temporary reviews add no server requests on entry beyond the
underlying existing reads. They do not modify server state, persist results,
or change live-server or physical Android acceptance requirements.
