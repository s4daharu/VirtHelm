# Review scoped observations and rename a local group

- **Incidents → Review nearby power workers** checks already-loaded direct
  guest worker intervals around the latest validated foreground CPU sample.
  A match is a timing observation, not a cause, and incomplete history
  cannot show that no operation occurred. See
  [guest power worker history](guest-power-worker-timeline.md).
- **PBS → Read sync jobs → Follow this job** compares one selected
  configured job across one manual Reload. Separate receipt times and
  the last completion reported by PBS do not establish that any particular
  snapshot was copied. See [sync job status](pbs-sync-job-status.md).
- **Connections → Site group → Rename group** previews the exact members
  and saves only their labels in one local metadata write. An unconfirmed
  save blocks conflicting connection edits rather than overwriting data or
  starting vault, network, or scheduler work. See
  [local site groups](local-connection-site-groups.md).

This checkpoint does not change live-operation capabilities or device,
server, and production acceptance requirements.
