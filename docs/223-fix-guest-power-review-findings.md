# Put power review blockers first

VirtHelm 0.1.180 puts blocked guests first in **Guests → Review guest
power**, with a count of blockers and reported state matches. A missing
or unknown guest state is distinct from a known state incompatible with
the proposed action. A node with ambiguous identity does not count as
confirmed online. The controller checks the exact profile, connection
generation and inventory before making any finding; old snapshots
cannot produce a state match.

This remains local planning. The screen explicitly says that it did
not check permissions or live state. It sends no requests, does not
submit power actions, and does not change existing single-guest behavior.

Socket-free Dio fixtures exercise a mixed review with unknown status, an incompatible
state, a different profile and a replacement inventory. A duplicate VMID
across guest types blocks the entire review. The fixture confirms zero review
requests. A 320dp/200% widget regression checks the summary, blockers,
and loss of the draft on foreground change. Live authorization, batch
submission and reconciliation remain open under AC-07.
