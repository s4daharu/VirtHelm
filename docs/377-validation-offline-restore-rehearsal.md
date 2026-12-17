# Offline backup restore rehearsal

The next step after [read-only preflight](92-implementation-restore-plan-preflight.md)
is a **test-only rehearsal** of one same-node QEMU or LXC restore to an
alternate VMID. VirtHelm cannot run this from the app. The simulator has
no HTTP, real credentials, server/guest/device access, persistence, or
production wiring. Its submit count records synthetic intent only.

1. Confirm the exact alternate VMID and require a newer observation with
   matching source archive and destination, a known matching archive
   creation time, and complete modeled source, destination and ACL checks.
   Preflight does not reserve the VMID or establish disk capacity.
2. Consume the confirmation once. Require a matching synthetic receipt
   and fresh task observations for that exact receipt. A missing or
   mismatched receipt, ambiguous task reply, or scope expiry while the
   outcome is open leaves the outcome unknown; never replay it. A failed
   task is not confirmation that partial changes were cleaned up.
3. Keep task success separate from a subsequent complete inventory
   observation of one matching, stopped, non-template target. Stale,
   partial or contradictory observations cannot confirm the target.
   Observing it does not establish disk integrity, bootability, or
   application recovery. Scope expiry preserves only prior test evidence.

Run from `app/` with `flutter test --no-pub test/restore_rehearsal_test.dart`.
The original synthetic branch does not implement real request or response shapes. The
upstream [QEMU implementation](https://github.com/proxmox/qemu-server/blob/master/src/PVE/API2/Qemu.pm)
and [container CLI reference](https://github.com/proxmox/pve-docs/blob/master/generated/pct.1-synopsis.adoc)
give separate starting points for reviewing those contracts. Version-specific
restore permissions, worker identities, networking and startup after restore,
capacity, crash-safe reservations and reconciliation with a real server
still need separate design, review, and acceptance. No production gates
were changed.

## Exact QEMU post-dispatch branch

The same test-only rehearsal also has an exclusive QEMU branch for
pre-supplied fictional receipt/status shapes from the pinned
[9.2-era source sample](restore-wire-source-evidence.md#fixture-only-qemu-post-dispatch-evidence).
The original synthetic QEMU/LXC receipt and caller-supplied outcome cannot
update that branch. It checks separate receipt, worker status and subsequent
target observations; none grants an operation, proves causal guest identity,
or releases a held alternate VMID.
