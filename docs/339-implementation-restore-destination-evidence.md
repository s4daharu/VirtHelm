# Keep restore destination evidence current

In **Guest → Recovery → Backups → Plan restore**, the alternate VMID
field now catches a visible cluster-wide conflict, even for a different
node or guest kind. It also catches a pending or uncertain VirtHelm
operation for that VMID. Change the destination before running
preflight. An ID absent from local inventory is not necessarily
free; the [existing read-only preflight](92-implementation-restore-plan-preflight.md)
still asks Proxmox to confirm it and checks the same archive, storage,
node and permission evidence.

Preflight shows that the ID **was free when checked**. Nothing is
reserved or submitted. An inventory refresh, changed storage observation,
or a new VirtHelm operation claiming the selected VMID retires the
result. An in-flight result from the old review is discarded and
cannot reappear after the local conflict clears. The existing archive,
foreground and connection checks still hide evidence when their scope
expires. Unrelated pending operations do not invalidate this target.

This extends BKP-007/008 with no new routes or background reads. It
does not support overwrite or cross-node restore, calculate restored disk
capacity, authorize a restore, or verify the archive. Synthetic widget
fixtures cover local cluster and reservation conflicts, a queued tap,
retiring a displayed result, and late replies after inventory or storage
changes. The socket-free restore acceptance fixture continues to check
the existing GET-only sequence. Live PVE, ACL and physical Android
accessibility remain separate acceptance checks.
