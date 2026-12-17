# Socket-free restore preview acceptance (AC-08 / PVE-H05)

The test in `app/test/restore_read_acceptance_test.dart` runs the production
controller and Proxmox gateway together with a local Dio adapter. Both
QEMU and LXC run under synthetic 8.4.0 and 9.2.0 version labels.

Each case first selects a real parsed archive fixture, then checks a
successful preview, denied VM permission, a storage permission map for
the wrong path, an unconfirmed target VMID, incompatible storage content,
and authentication revoked during the last permission read. A new read
using the revoked session yields no result and sends no requests.

The adapter enforces the configured origin, token, no redirects, GET-only
method and exact query fields. The preview sequence verifies a fresh
archive query scoped to the guest, the server VMID assertion, the exact destination permission paths, and the
[source ACL paths](restore-source-access-evidence.md). Shared source and target
storage uses one permission observation. Separate failure cases show that
a denied, wrong-path, incomplete, or unavailable source access report cannot
complete the preflight; a malformed-body 401 still retires the session; a
retired page prevents later ACL reads. The fixture never creates a task or
submits a restore.

This covers app-side behavior using hand-authored responses for existing
[restore preview contracts](92-implementation-restore-plan-preflight.md),
not captured version evidence. Live Proxmox 8.4/9.2 ACL acceptance,
physical Android accessibility, and any restore execution remain open.
