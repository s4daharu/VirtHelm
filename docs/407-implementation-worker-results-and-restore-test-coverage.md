# Repeated worker results and restore-test coverage

## Repeated worker results

Tasks can review distinct, completed workers with non-OK results grouped
by exact visible node and operation, using the currently accepted bounded
task window. Completions are reported in UTC. Incomplete, malformed and
contradictory information is handled separately. This is not a failure
rate, work on the same guest, evidence of causation, or advice to re-run
an operation. The review does not read or display worker logs, raw task
identifiers, account identities or raw exits.

## Restore-test coverage

Guest → Recovery → Backup evidence can show which already-loaded reported
PVE archives have a matching local external test record, including whether
the newest reported archive has one. The review withholds uncertain
findings and keeps recording a result separate from proving recovery.
See [restore-test coverage review](restore-test-coverage-review.md) for
archive identity, listing expiry and the temporary read-only filter.

Neither adds an API request, alters access, or performs a server operation.
Synthetic tests do not establish live ACL, restore readiness, or device
acceptance.
