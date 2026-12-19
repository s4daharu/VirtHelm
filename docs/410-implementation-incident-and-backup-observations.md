# Compare loaded incident and backup observations

## Incident node timeline

From an eligible current node incident, **Review node timeline** puts a
reported node observation or the original foreground CPU warning beside
completed worker intervals from the same node's already-loaded task history.
The UTC window is 15 minutes on either side of the observation. It shows
reported timing, not incident onset, causation, or complete node activity.
The [scope and evidence rules](incident-node-timeline.md) describe what is
discarded and when the review expires. Opening the view adds no server read.

## Backup job inclusion observations

Mark an eligible inclusion report, then use the existing manual reload
to compare the next report for the same job. The review distinguishes newly
reported and no-longer-reported guest rows, and compares included/excluded
volume counts only for comparable entries. It does not prove that a job
ran, identify a changed disk, or verify backup health or recoverability.
The [scope and evidence rules](backup-inclusion-comparison.md) describe
which partial or ambiguous reports are withheld.

Both reviews are read-only and temporary. Existing permissions, requests,
credentials, retention and live-operation acceptance gates are unchanged.
