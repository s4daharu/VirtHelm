# Guest power holds across a simulated restart

This is a bounded restart fixture for [guest power execution modeling](341-validation-batch-power-execution-fixture.md),
not an app or server operation journal. It uses a final in-memory store
with an atomic compare-and-replace contract. Tests reopen the most recent
committed encoded image as the next simulated process. No existing
guest action, review screen, profile, preference, credential store, or
gateway uses it. There is no command or replay method.

## Preserve uncertainty before an attempt

- Persist the hold before giving the simulator a one-use receipt callback.
  A crash, missing or rejected receipt, or failed receipt write leaves
  that hold unresolved. The same profile and cluster VMID stay blocked
  after a reconnect or a configuration change. Receipt shape alone
  never clears a hold.
- Keep at most 32 holds in an authenticated, versioned image under
  16 KiB. Capacity exhaustion never evicts an unresolved row. Only
  counters and distinct HMAC-SHA256 digests leave the fixture; no
  profile, hostname, configuration, guest name, VMID, action, UPID or
  credential appears in clear. The caller supplies a separate synthetic
  32-byte key; the image contains no key or decryption data.
- Missing recovered data, a wrong key, corruption or an unsupported
  format is unavailable, not empty. Initialization is reserved for
  explicitly new fake storage. Opening a new journal owner on the same
  fixture store retires the old owner. Old inventory tickets cannot
  remove a successor reservation.

## New exact evidence after restart

For a previously recorded receipt, independently supply the exact
task ID and a definitive terminal reply for the original profile,
configuration, guest and action. The fixture compares keyed bindings
and uses the [PowerBatchOutcomes reducer](334-implementation-guest-power-outcomes.md)
for task and guest-state reconciliation. Start a new clean inventory read
**after** obtaining the ticket. Old, oversized, inconsistent, partial or
wrong-scope observations cannot release the hold. Neither can an
unavailable store. A task with no recorded receipt remains blocked even
if inventory now looks right. There is no manual unlock in the fixture.

A digest cannot reconstruct the task ID; a future implementation would
need independently authorized task history and current inventory, a
real atomic persistence and key-management design, and an explicit
operator recovery path. The authenticated fake image detects edits but
does not detect rollback to an older authentic image, lost durable writes,
or device-storage and process-death failures. The caller must still know
when a read actually began; its timestamp is not transport attestation.
Production use and live PVE or Android acceptance remain out of scope.

From `app/`, run `flutter test --no-pub test/guest_power_recovery_journal_test.dart`.
