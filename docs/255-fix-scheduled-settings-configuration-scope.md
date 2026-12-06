# Expire an open schedule when its connection configuration changes

VirtHelm 0.1.212 ties the Scheduled checks page to the saved connection
configuration it opened with. Replacing an API token at the same URL
now expires the page, clears the visible policy and run evidence, and
requires reopening Scheduled checks to see the current policy. Late
reads and old controls cannot put that policy back on screen or reuse
it with the new credentials.

Edits to the schedule are unavailable while a connection update is in
progress. The existing opt-in, notification permission and hostname
verification requirements still apply. This does not change workers,
intervals, background requests or credential storage.

Synthetic widget fixtures cover a loaded schedule and a delayed read
across credential replacement, including a tap on an old control.
Physical WorkManager and live authentication acceptance remain open.
