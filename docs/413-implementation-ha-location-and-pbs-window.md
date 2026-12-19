# Inspect HA locations and PBS dates before maintenance

These independent reviews use reports that the app has already accepted.
Neither sends a request or starts a server operation.

- **Cluster status → High availability → Compare reported guest locations**
  puts the HA and inventory locations alongside their separately dated
  observations. Agreement, difference and not-comparable states do not
  establish placement, relocation, failover, or maintenance readiness.
  See [HA location evidence](ha-guest-location-review.md).
- **Backup Server → job list → Review maintenance window** compares the
  selected datastore and job type's reported next times against a local
  UTC interval. Missing evidence, disabled scheduling, and times already
  due when read are kept separate. This does not predict recurrence,
  confirm job execution, or certify a safe time for maintenance. See
  [PBS window evidence](pbs-job-maintenance-window.md).

The existing permissions, connection behavior, and live acceptance gates
are unchanged.
