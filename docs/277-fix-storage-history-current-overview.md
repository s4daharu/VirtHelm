# Require a current storage overview to load capacity history

VirtHelm 0.1.235 does not use a retained storage overview row to authorize
capacity history after an overview refresh fails. The Capacity tab can
still show the last-known overview. Existing history is cleared when the
target is no longer current, and recovery requires a new explicit load.
A usable row from a fresh, partially successful storage overview remains
eligible.

Pending history reads are tied to the storage observation from which they
started. An old result or authentication failure is discarded if the
observation has been replaced. A routine successful refresh with the same
visible storage does not clear an already loaded chart. No request is
added or replayed, and storage, credentials and permissions are unchanged.

Synthetic controller checks cover a denied storage overview with retained
rows, partial recovery, a delayed history result and an expired 401. The
widget check verifies chart retention on success, clearing on overview
loss and explicit reload on recovery.
Live storage ACLs and physical Android remain open.
