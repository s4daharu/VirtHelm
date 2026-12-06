# Keep backup schedule evidence in the foreground session

VirtHelm 0.1.215 scopes backup schedules, inclusion and gap reports, and
destination observations to a single foreground visit as well as the
validated connection. Leaving the app hides the loaded job details,
and late replies (including authentication denials) cannot change the
resumed session. Returning to the app does not reread backup jobs.
Reopen Backup schedules to request current results.

The destination's refresh control checks its scope again before
requesting current storage inventory. No endpoints, permissions,
storage policies or scheduled tasks change. Tests cover hiding and
reopening loaded jobs, discarding a stale authorization denial,
and ignoring an obsolete destination refresh control. Physical
Android lifecycle and live PVE ACL validation remain open.
