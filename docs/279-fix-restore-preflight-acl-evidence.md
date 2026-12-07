# Restore planning: distinguish denied ACL reads from missing privileges

A 403 during either of the destination permission reads now yields a blocked
preflight with the denied check identified. Successful archive, storage and
VMID observations and the other permission result remain visible. An
authenticated response that simply lacks a privilege still reports the
missing privilege. A 401 still invalidates the authenticated session.

The existing fresh-inventory guard still refuses a conflicting source VMID
before looking up its archive. The local VMID operation lock is checked at the end
of preflight so a plan cannot mark an already-pending local target available
while the permission reads finish.

These checks reuse the existing read-only restore plan; no authorization,
mutation or recovery guarantee is added. Synthetic tests exercise 403
on each permission path, a later 401 and a conflicting source VMID.
Live restricted-ACL and physical Android checks remain open.

## Incomplete reports (0.1.241)

An HTTP success is not enough to conclude a privilege is absent. The
requested path must be present and the reported list must be complete to
say the token does not report a privilege. A malformed or capped list
without the privilege remains unknown. An explicit valid grant on the
exact path remains positive evidence even if unrelated entries were
unreadable. These are read-only reports, not restore authorization.
