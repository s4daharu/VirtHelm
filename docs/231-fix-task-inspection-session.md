# Expire task details when the read session ends

VirtHelm 0.1.188 scopes task status and log pages to the validated read
session, not just the selected connection and its generation. Losing the
network, losing authentication, or replacing the connection configuration
invalidates the inspection even if the same profile remains selected.

The controller drops a pending result after invalidation, and does not
start the log read if status finished in an expired session. A 401 ends
the inspection; a 403 on logs can still show task status while the rest
of the read session remains valid. An open detail screen drops its
loaded page and disables refreshing. Reopen the task after the connection
recovers to make a new explicit read. No new calls, logging, credentials
or persistence were added.

Synthetic tests exercise network loss during both reads, authentication
rejection and an open page invalidated without switching profiles. No live
server or physical Android validation was performed.
