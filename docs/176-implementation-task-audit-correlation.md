# Read-only task audit correlation

VirtHelm 0.1.134 links **This session** operations to **Recent server tasks**
only when each source has exactly one row with the same node and full Proxmox
task ID (UPID). A matching server row is marked **Tracked in this session**.
Similar operation names, VMIDs, actors or timestamps are not a match.

Open **Tasks → select a task → Task evidence** to compare the session-recorded
outcome and timestamp with the recent server history state, reported actor,
and available start/end timestamps. Times are labelled UTC. The observations
remain separate: a server history row does not rewrite an uncertain session
outcome, and that row may not agree with a newer status read. Missing or
duplicate evidence is not filled from the other source. Existing stale or
partial history warnings follow the server evidence into the details page.

The join uses only the active connection's loaded rows. It does not widen the
[existing Proxmox task reads](https://github.com/proxmox/pve-manager/blob/master/PVE/API2/Tasks.pm)
or derive actors from UPIDs. It adds no endpoints, permissions, background
requests, exports, persistent audit records or task mutations. Opening task
details still uses the existing on-demand status and log reads. Changing the
profile or connection generation invalidates the view.

This is the first read-only INF-07 slice, not an authoritative audit trail.
Proxmox ACLs and recent-task limits still apply. It does not attribute the
cause of an incident, infer a relationship with a current guest from its VMID,
or prove that an unmatched operation did not occur. Historical correlation,
live PVE 8.4/9.2 ACL evidence and physical accessibility remain separate gates.

Local verification: 656 Flutter tests with coverage, 24 Python tests, pinned
Dart format/analyze, generated runner hardening and ARM64 Flutter bundle.
The local native APK build could not download Gradle. Hosted Android CI
remains the exact-source native build gate.
