# Source access in the read-only restore preflight

In **Guest → Recovery → Backups → Plan restore**, the same explicit **Run
preflight** review can now report the active token’s two source privileges:

- `VM.Backup` on the original, freshly matched archive guest VMID.
- `Datastore.AllocateSpace` on the uniquely matched source backup datastore.

This covers the ordinary same-node alternate-VMID file archive path from the
[pinned upstream source review](restore-wire-source-evidence.md), limited here
to PVE 8.4/9.2 release labels, certificate verification enabled, exact
`vzdump` QEMU/LXC identity and configured directory/NFS/CIFS backup storage.
The release label does not verify the installed package tuple. Unsupported
sources (including PBS in this slice), missing archive evidence, and ambiguous
or incomplete storage observations do not trigger new source ACL reads.
Storage identity is counted before checking whether the row is enabled,
active, and backup-capable; a disabled duplicate does not disappear.

Destination ACL evidence remains separate and is observed first. The
preflight uses the existing exact-path ACL endpoint at most once per path:
up to four ACL GETs, three when source and destination datastore are the
same. These ACL reads do not retry. Denial, unavailable or incomplete
reports, and missing privileges never imply a grant or hide independently
observed destination evidence. A positive result is an explicitly reported
privilege on the exact path, not permission inferred from an archive or
another role. An authentication rejection invalidates the authenticated
review even if its error body cannot be decoded. Closing or covering the
owning page, replacing the selected archive or destination observation, or
losing the foreground/authentication scope retires the in-flight review.
A pending response does not repopulate it or trigger more ACL reads.

Both source privileges must be reported for **Preflight complete** and the
existing [read-only handoff](restore-operator-handoff.md). An exact reported
grant is only evidence about the current token, not proof that Proxmox
will allow a real restore. No ACL changes, new permission requirements
for unrelated app features, verification tasks, reserve, replay, or
restore request are made. Integrity, isolation, capacity, trusted cluster
identity, durable holds and real server/device acceptance remain separate.
