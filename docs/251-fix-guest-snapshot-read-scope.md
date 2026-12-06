# Expire stale guest snapshot listings and reviews

VirtHelm 0.1.208 ties snapshot listings to the validated connection,
the foreground session, and the fresh inventory observation identifying
one exact guest. An ambiguous VMID cannot supply snapshot details. Losing
read access or replacing that observation clears both the listing and the
ancestry view, including replies that arrive after recovery. Select
**Load snapshots** to read again; recovery never reloads the page itself.

An already open rollback or deletion review expires with its source
listing. This does not change server-side preflight or what operations
are offered. Controller and widget fixtures verify read isolation and
review expiration without sending writes. Physical Android, live ACL
and destructive-operation testing remain open.
