# Cancel snapshot creation before a stale verification read

After typed approval, the snapshot flow still checks the original guest,
connection, and review before sending any request. Reserving a guest's
operation can synchronously notify listeners. The controller now checks
the scope again immediately after that notification and before the first
fresh-inventory GET. If the target, foreground session, or initiating
screen is no longer current, it releases the unused reservation.
It does not perform a verification GET or submit a snapshot from that review.

The guest page checks that it remains the frontmost route when the typed
approval returns, and carries that check into the existing submission
flow. A completion does not place a message over a different route.
If a request has already been sent, the existing task tracking and
uncertain-outcome handling remain responsible for it.

The [readiness checks](353-implementation-snapshot-create-readiness.md),
existing final revalidation, same guarded single POST, and snapshot
limitations are unchanged. This change adds no permission, API endpoint,
RAM-state capture, or action. Synthetic tests exercise the reservation
notification race and a replaced screen at approval. Live PVE 8.4/9.2
and physical Android acceptance remain open.
