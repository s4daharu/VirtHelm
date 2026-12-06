# Reported PBS snapshot verification

VirtHelm 0.1.172 shows the last verification result **reported by PBS**
beside each snapshot in **Browse Backup Server**. It keeps the existing
protection label separate. A passing report does not prove the copy on
this datastore was reverified or that a restore will work.

The browser reads the optional `verification.state` in the existing
scoped snapshot-list response. It shows *passed* and *failed* only for
recognized results with a task reference. Missing reports and unrecognized
or malformed results are labeled separately, and a malformed optional
result does not hide the snapshot. Duplicate returned snapshots with the same
time are not used as verification evidence. The task reference is neither retained
nor shown. There are no new requests, permissions, connections, downloads,
or verification jobs. Existing foreground and namespace/group boundaries
still apply.

Source evidence: [snapshot response and state definitions](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/pbs-api-types/src/datastore.rs#L451-L481)
and the [snapshot-list implementation](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/datastore.rs#L516-L552)
in the historical mirror, plus [upstream verification-state discussion](https://lore.proxmox.com/pbs-devel/20261113142148.569471-7-c.ebner%40proxmox.com/T/)
and the [PBS verification and recovery guidance](https://pbs.proxmox.com/docs/maintenance.html#verification).
The mirror is not an exact PBS 4.2 runtime contract.

Synthetic tests exercise both recognized states, absent or malformed
metadata, the existing request allowlist, and the 320dp/200% snapshot
view with late replies discarded. Live PBS and physical Android tests
remain open. This does not implement verification or a restore test.
