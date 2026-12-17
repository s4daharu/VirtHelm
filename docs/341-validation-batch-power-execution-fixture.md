# Offline batch power execution fixture

This page records the first, in-memory reservation fixture. The later
[journal handoff](356-validation-batch-power-journal-handoff.md) replaces its
reservation set without changing the read-only app boundary.

This extends the [per-guest outcome reducer](334-implementation-guest-power-outcomes.md)
for GUEST-023 / AC-07. The app's [power review](330-implementation-guest-power-checks.md)
is still read-only. The runner accepts only a final in-memory scripted
gateway. Its submit event is a trace entry, not a server request. There
is no production gateway, app route, endpoint, token, network, background
worker or persisted operation state.

One fixture copies the review of at most ten distinct VMIDs. A separate
explicit confirmation names the same action and an exact set of checked
guest objects. A blocked, duplicate or replacement guest invalidates
that confirmation instead of silently shrinking the set. A confirmation
cannot be consumed twice or used by another fixture. A scripted gateway
runs only one fixture at a time. It holds a profile/generation/VMID
reservation from first submit until definitive reconciliation. A replacement
review using that same fake gateway cannot replay an unresolved guest.

The fixture processes confirmed guests one at a time in review order:

1. Recheck the script's permission and state finding against clean
   inventory read for this step. Reject a snapshot that predates the
   read, an ambiguous or offline node, changed identity or changed state.
2. Record one synthetic submit intent. An absent, malformed or
   mismatched receipt is unknown, not a reason to submit again.
3. Read at most three task replies. Continue only on a valid running
   reply. Task-log lookup failures and unclear status, plus PVE
   [non-error warnings](https://github.com/proxmox/pve-common/blob/master/src/PVE/UPID.pm#L70-L103),
   are not definitive outcomes. These fixtures only corroborate an
   unambiguous OK as success.
4. Begin a new inventory read after a definitive task result. Retain the
   task result separately if clean exact-target reconciliation is
   unavailable. Individual ambiguous outcomes never replay and do not
   substitute for a different guest's outcome.

Each step waits at most five seconds in the fixture and ignores late
results. Scope includes the exact profile and generation, route owner,
foreground, network and authentication/configuration epochs, and
inventory observation. The caller must rotate those observations or call
cancel on route cover, lock, background, reconnect or auth loss. No new
step begins after invalidation. A pending submit or task status becomes
unknown; a known terminal task result is retained if only reconciliation
is invalidated. An in-flight future cannot be taken back. No live
authentication, transport cancellation, batch writes, production
cross-screen reservations, durable recovery or Android behavior is established.

Run `flutter test --no-pub test/guest_power_execution_fixture_test.dart test/guest_power_outcomes_test.dart`
from `app/`.
