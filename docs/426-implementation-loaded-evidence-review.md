# Review already-loaded task, PBS, and certificate evidence

- **Task details → Task insights → Review clue lines** shows the reported
  lines and adjacent context behind a recognized clue on one usable log
  page. This is not a diagnosis or full-log search. The sanitized handoff
  is unchanged. See [Task insights](task-insights-preview.md).
- **PBS → Snapshots → Browse by UTC day** indexes the exact accepted
  group's reported timestamps in a seven-day UTC view. A date with no
  reported snapshot does not establish a missed backup or restore readiness.
  See [PBS snapshots by UTC day](pbs-snapshot-days.md).
- **Node → Inspect → Certificates → Review expiry window** compares
  reported stored-certificate end dates with a selected UTC window
  anchored at the accepted read. This does not verify endpoint identity,
  TLS validity, or renewal. See [stored certificate dates](186-implementation-node-certificates.md).

The three views use existing foreground reads. They do not request
more data when reviewing, change server state, schedule work, or alter
live-server and Android acceptance requirements.
