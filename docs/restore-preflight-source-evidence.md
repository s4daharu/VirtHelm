# Source evidence in restore preflight

In **Guest → Recovery → Backups**, a completed preflight displays the
re-confirmed source volume and its reported creation time in UTC, if
reliable. Missing creation time is explicit. If the archive could not
be re-confirmed, the result does not repeat its unverified metadata;
independent destination checks are still visible.

A device-local external restore report appears separately only when
the complete, scoped archive list has a report for the selected archive
and the fresh preflight returns the same archive metadata fingerprint.
A changed creation time or recorded size will not inherit the old
report. A displayed report is user-reported, not verified by VirtHelm,
and does not affect the preflight result.

This changes presentation only. No new reads or writes to PVE, local
preference writes, execution controls, or restore authorization were
added. Neither the preflight nor the metadata fingerprint verifies
archive contents, integrity, or recoverability.

See [the read-only preflight scope](92-implementation-restore-plan-preflight.md).
