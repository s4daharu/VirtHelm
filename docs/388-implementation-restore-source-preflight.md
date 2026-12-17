# Read-only restore source permissions

The alternate-VMID restore planner distinguishes archive visibility from
permission evidence. In the supported scope, it checks the recorded source
guest's `VM.Backup` grant and the source datastore's
`Datastore.AllocateSpace` grant separately from the destination grants.
An archive or datastore row is not a substitute for that permission evidence.
The [source review](restore-wire-source-evidence.md) describes the pinned
server references and the limits of this planning slice.

The permission reads run only for an explicit current review with an exact,
unambiguous source. A shared source and destination datastore is read once.
Leaving or replacing the review prevents further reads and discards late
results. Authentication loss stops the check; unavailable or denied source
evidence does not erase destination evidence that is still in scope. An
unsupported or incomplete source cannot produce a completed preflight.

This remains read-only. No grant shown in the app authorizes a restore or
verifies archive integrity. The [Android fixture](power-fence-android-fixture.md)
and [profile binding fixture](power-fence-profile-binding.md) are independent
test-only prerequisites. They neither migrate profiles nor unlock, clear or
submit operations. Compile-only checks do not verify Android runtime
durability, and local evidence does not establish rollback protection or a
stable cluster identity.
