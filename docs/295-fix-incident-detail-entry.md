# Check current evidence before opening incident details

VirtHelm 0.1.257 shows a detail link on a current Incidents card only
when its target is available in the active foreground read session.
A node or guest must be uniquely present in fresh inventory. A storage
link additionally requires a current storage observation for that
exact node and pool. A task need not have fresh guest inventory, but
its exact node and UPID must still be listed in task evidence.

A queued tap rechecks its session, incident occurrence and target
before navigation. A replacement resource or recurring incident
cannot inherit the old tap. The signal remains visible and reviewable
when the detail link is unavailable. This change neither opens
details automatically from notifications nor changes endpoint
access, incident evaluation or mutation eligibility.

Local widget tests exercise current navigation, old-session and
replaced-row taps, ambiguous guest IDs and expired storage evidence.
Live ACL and physical Android validation remain open.
