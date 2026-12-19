# Compare PBS job times with a maintenance window

In **Browse Backup Server**, select a datastore, then **Read verification jobs**,
**Read prune jobs**, or **Read sync jobs**. Choose **Review maintenance window**
on that list. Enter both UTC times as `YYYY-MM-DD HH:MM[:SS]` and choose
**Compare reported times**. The interval includes its start but not its end;
use a positive span no longer than seven days. No date is assumed.

The comparison uses every usable job in that one accepted, permission-scoped
response, even if the current search, outcome filter or list page hides it.
Matching job IDs and reported next times are ordered by time, then job ID.
The local list-receipt time tells you when the evidence was observed. A time
already due at receipt is labeled; it is not a record of execution. Times that
fall outside the window, jobs without usable next times, disabled prune jobs and
prune jobs with unconfirmed scheduling are counted separately. Missing or
omitted rows are not evidence of absence.

This compares a single reported next time per job, not a recurring schedule,
a past run, duration, overlap, or a recommendation that the window is free.
It does not combine multiple job types or datastores. The existing response
caps and scope checks apply. Nothing is fetched, cached, logged or written
by the comparison. Editing a boundary removes the old result. Closing the
review, starting a new list read, navigating away, covering the session,
backgrounding the app or disconnecting retires the local review.

Sources are the accepted, typed `next-run` fields already described in
[verification jobs](352-implementation-pbs-verification-job-summaries.md),
[prune jobs](358-implementation-pbs-prune-job-summaries.md) and
[sync jobs](pbs-sync-job-status.md). No calendar expressions, prior completion
times, UPIDs, raw configuration or new API permissions are used to predict
another occurrence.
