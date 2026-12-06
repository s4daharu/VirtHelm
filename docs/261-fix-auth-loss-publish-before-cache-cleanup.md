# Publish authentication loss before cache cleanup

VirtHelm 0.1.218 tells open screens that the connection lost access as
soon as Proxmox returns an accepted authentication rejection. It
invalidates the current read session and clears in-memory offline
observations before waiting for local cache erasure. A slow preferences
write no longer delays that redraw. The profile-scoped erasure is still
queued before listeners run, and the original guards still reject
stale-session replies.

A socket-free regression holds cache cleanup open and verifies that
listeners already see the authentication failure, unavailable fresh
inventory, disabled writes and no in-memory cached snapshot. Once the
cleanup is released, both persisted caches for that profile are erased.
No new endpoints, permissions or retry policy are added. Physical
Android rendering and device-storage acceptance remain open.
