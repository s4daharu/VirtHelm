# Find Backup Server jobs by last reported result

Open **Read verification jobs** or **Read prune jobs** for a datastore. Use
**Last job result** to filter the jobs already returned by PBS, then narrow
them by [job ID or namespace](366-implementation-pbs-job-namespace-search.md).
The control appears when multiple jobs are loaded or an outcome is already
selected. It includes loaded rows beyond **Show more**, sends no requests and
does not search omitted jobs or jobs hidden from the session.

**Other result reported** means an otherwise usable status did not match either
completed category; VirtHelm does not infer a failure. **Not reported** means the result was absent;
**Could not be confirmed** means VirtHelm could not interpret it. These are
last reported results, not a live job check, a snapshot integrity verdict or
proof of recovery. A partial response remains labeled even if nothing matches.

**Reload** keeps the filter but replaces the rows. **All results** clears
only the outcome choice, not the search text. Leaving the job list or ending
the session clears the choice; nothing is saved.
