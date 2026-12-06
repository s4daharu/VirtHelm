# Refresh after returning during a slow read

VirtHelm 0.1.174 fixes a missed refresh when the app returns to the
foreground while a previous request is still running. It lets that
request finish, then starts one current read if the same connection
and foreground session are still eligible. Multiple background/resume
cycles during a slow request do not queue multiple reads.

The follow-up is discarded if the app goes back into the background,
switches connections, loses the network, or observes token rejection
before the older request finishes. It never retries a rejected token
or replays a write. Existing automatic refresh settings and detached
or offline connection recovery are unchanged.

The follow-up can provide fresh evidence to foreground alerts; the
older request still cannot clear an alert after a foreground change.
Synthetic tests hold an inventory request through repeated state
changes and verify one follow-up in the newest foreground session,
none after returning to background, and none after a 401. Physical
Android lifecycle and live Proxmox validation remain open.
