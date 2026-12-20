# Find the current guest using a reported worker ID

In **Task details → Task evidence → Find current guest by reported ID**,
review one visible same-node candidate, then explicitly choose **Open guest
overview** if it is the guest you want to inspect. The two observations
show different times: one for task history and one for inventory. The ID
may have been reused; the match is not proof this guest was the worker's
target or that the worker changed it.

This is available only for a corroborated, completed direct VM or
container start, stop, shutdown, or reboot worker with an exact reported
ID. It checks the known worker against the current accepted task window
and chooses only a unique, visible current guest of the same type and ID
on the same exact node. Aliases, partial or conflicting identities, known
discarded task rows, migrated targets and templates withhold the link.
Backup, HA request and arbitrary task types are not mapped.

The preview uses only the existing local observations and does not store,
copy, share, fetch more data or perform an operation. Leaving, replacing
the inspection or covering the preview retires it. Exact scope is checked
again when opening the existing Overview, whose normal screen behavior
is unchanged. Synthetic tests do not establish historical attribution,
permission to act, or live and physical-device acceptance.
