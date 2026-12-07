# Expire task details outside the foreground
VirtHelm 0.1.233 limits on-demand task status and log inspection to the
foreground connection session. Leaving the foreground clears the open
detail page; resuming never reopens the log or replays its status request.
Go back and reopen the task to request a new inspection.

An obsolete status reply cannot start the next log GET. A late log reply
cannot restore an expired page, and a late authentication failure from
an expired task inspection cannot invalidate the resumed session. Existing
profile, network, authentication and exact task identity checks remain in
place. Resume still refreshes ordinary inventory as before. This does not
alter task polling, log pagination, Android screenshot protection or
server permissions, and adds no endpoints, writes or persistence.

Controller fixtures hold each of the status and log stages over a
background/resume boundary; a widget check covers clearing the displayed
log and requiring an explicit reopen. Physical Android lifecycle behavior,
live task-log ACLs and independent security review remain open.
