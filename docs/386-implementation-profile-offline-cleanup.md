# Profile-scoped offline cleanup

Manage connections can clear one reviewed saved profile's local offline
overview counts and guest inventory, even while that profile is inactive. The
action leaves credentials, cache consent, other profiles, scheduled checks,
and unresolved guest operations alone. It sends no server request.

The confirmation names the saved profile and origin. A profile or foreground
change, an abandoned review, or a different configuration cannot authorize
queued deletion. A refresh that began before the clear may still update the
live view, but cannot put the previous observations back into either cache.
A later successful refresh can store fresh data if the existing options
allow it. See [offline data behavior](09-error-offline.md).

If either removal is not confirmed, the app does not say that both snapshots
were removed. It can suppress rejected reads for the current process, not
prove a device-wide secure erase or persistence across abrupt shutdown.

This addition does not enable restore submission or a crash-durable operation
reservation. The [operator handoff criteria](381-operator-workflow-readiness.md)
and [release acceptance handoff](278-release-acceptance-handoff.md) remain
separate.
