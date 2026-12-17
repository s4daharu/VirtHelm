# Restore acceptance foundations

This checkpoint adds no new restore action. The dormant
[retained-operation hold contract](retained-operation-hold-contract.md)
requires an exact reservation and separate read-back before it can produce
an inert one-use confirmation. Missing or uncertain retained state fails
closed. There is no application adapter, capture of credentials, network
dispatch, retry, settlement or release path.

The offline [controlled restore lab record](controlled-restore-lab-record.md)
checker separates approved scope, signed build evidence, worker results,
independent target observations and retained-state cases. It validates the
shape and agreement of submitted records, not whether the observations are
true. It cannot authorize testing, restore execution or a release.

Production restore and restart-safe app operations are still gated. A
retained-installation threat model does not establish rollback protection,
trusted cluster identity or lineage after total state loss. An independently
reviewed adapter, controlled Proxmox evidence and Android runtime
acceptance remain separate from these local tests.
