# Plan a maintenance window from the PVE backup schedule index

From **Home → Backup schedules → Plan a maintenance window**, enter the
start and end in UTC, then choose **Review next starts**. The window must
be in the next 90 days and last at most seven days. The start is included;
the end is excluded. All jobs in the accepted cluster schedule list are
considered; the view cannot determine which node or guest will run a job.

The planner uses only the server's single reported next start for each
enabled job. See the pinned [PVE 8.4 and 9.2 schedule sources](observed-backup-task-followup.md#why-this-is-not-scheduled-job-status).
It does not expand calendar expressions. A job whose next start is before
the window may recur inside it or still be running. Equal estimates are
preserved for all matching jobs; alphabetical order within a tie is not
execution order. Disabled jobs, unknown enablement and absent, already-due,
noncanonical or more-than-366-day estimates are reported separately.
An unreadable, truncated, over-limit or case-ambiguous list yields no
agenda totals. Even an empty complete list is only this authorized read;
no result certifies a conflict-free window, guest coverage or successful run.

The reported UTC read time and the local assessment time are distinct.
The planning form expires no later than five minutes after the read,
and is cleared on schedule reload, route coverage, loss of foreground,
lock, access loss or connection change. A fresh plan after expiry requires
an explicit reload. Editing a time clears the result. No added API call,
schedule change, recovery operation, background task, export or saved plan.
The offline tests are not live PVE or Android device acceptance.
