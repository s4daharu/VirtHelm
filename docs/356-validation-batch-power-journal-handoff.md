# Guest power fixture: confirmed batch to recovery journal

The [scripted batch runner](341-validation-batch-power-execution-fixture.md)
now uses the [recovery journal](344-validation-guest-power-recovery-journal.md)
as its only source of unresolved holds. The same runner can use the
in-memory store or the [anchored temp-file store](350-validation-guest-power-anchored-disk-fixture.md).
A submit still means a trace event in a fake gateway. The app's
guest-power review is unchanged and cannot send a batch command.

- **Before a synthetic submit:** use the original reviewed guest and
  action, recheck live-shaped evidence, then have the journal acknowledge
  the hold. A missing, blocked or unavailable journal cannot issue an
  attempt. A stage that may have committed but did not acknowledge also
  produces no submit event.
- **Before synthetic polling:** acknowledge a journal write for the
  exact task receipt. An ambiguous, rejected or unrecorded receipt
  keeps the hold and does not start polling. There is no automatic retry.
- **Before settlement:** pass the definitive task observation to the
  journal, then obtain a new clean inventory response for that ticket.
  The same protected journal completion determines settlement. A
  failed journal clear leaves the batch row unknown without erasing a
  separately known task outcome. A lost clear acknowledgement can still
  be discovered by reopening the already-committed journal.

Remaining work stays tied to one route, profile, connection generation,
configuration and the foreground, network, authorization and inventory
epochs. The route is checked just before the journal clears a hold as
well as around synthetic reads. After the last scope callback, each event
also rechecks the current journal image and its exact lease, receipt or
read ticket where applicable. Revocation leaves the hold intact and
stops the old draft. The hold itself is keyed to profile and VMID, not
route, generation, or configuration, so reopening or editing that profile
cannot bypass it. Clearance still requires the exact original configuration.
This fixture is not a reservation across distinct profile IDs or real servers.

Offline tests split a target across fake gateways and simulated restarts,
insert reserve, receipt and clear faults, and revoke scope inside the
journal's evidence-validation clock. No real endpoint, profile storage,
batch command, application wiring, physical device, OS durability or
process-death claim is added. Recovery requires the original exact receipt
and fresh independent evidence; the journal provides no replay path.

From `app/`, run `flutter test --no-pub test/guest_power_journal_execution_fixture_test.dart test/guest_power_execution_fixture_test.dart`.
