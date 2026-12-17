# Comparing two loaded Backup Server recovery points

In the read-only PBS browser, select two distinct recovery points from the
same loaded snapshot list. The comparison shows reported timestamps, sizes,
verification and protection states, plus the elapsed gap when known. Missing
values are not treated as false. Ambiguous duplicates are not selectable.
Selection and comparison make no requests, and the view retires on reload,
navigation or session loss.

The [PBS comparison contract](pbs-snapshot-comparison.md) explains the exact
scope and limited evidence. This view does not recommend a snapshot or prove
its integrity, trustworthiness, storage capacity or restore readiness.

The separate [offline restore rehearsal](377-validation-offline-restore-rehearsal.md)
now models a QEMU receipt, an exact worker response and independent target
evidence as distinct observations. It does not issue any request or
authorize retry, cleanup, durable settlement or restore execution.
