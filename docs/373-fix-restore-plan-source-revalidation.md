# Reconfirm the selected source archive before restore planning

In **Guest → Recovery → Backups → Plan restore**, the existing GET-only
preflight re-reads the selected source archive. The volume ID must have
one claimant in a complete response for the selected storage, and the
claimant must match the guest kind, node, storage, and VMID. An incomplete
response, including a scan limit or omitted malformed rows, cannot establish
that the selected source is the only match.

If the selected archive already had a reported creation time, the fresh
response must report the same instant. A different or missing time blocks
the source check and asks the operator to refresh and select the recovery
point again. When revalidation fails, the review does not present an old
archive size as confirmed. Its independent destination observations can
still be shown; target available bytes are not a restored disk size or a
claim that the restore can fit.

The existing [read-only preflight](92-implementation-restore-plan-preflight.md)
and [destination scope](339-implementation-restore-destination-evidence.md)
continue to use the same endpoints and guards. The change does not submit a
restore, reserve a VMID, or verify archive integrity.
Synthetic controller, adapter and widget checks cover incomplete evidence,
contradictory volume claims, creation time, and display of independent
destination evidence. Live PVE 8.4/9.2 and physical Android acceptance remain open.
